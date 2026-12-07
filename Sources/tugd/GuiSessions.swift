import Foundation
import Synchronization
import TugCore

// Linux GUI sessions: the agent reports them, and each one gets a window host, a Tug Linux App process of its own.
final class GuiSessions: Sendable {
    private let agent: GuestAgent
    private let hosted = Mutex<Set<String>>([])

    init(agent: GuestAgent) {
        self.agent = agent
    }

    func answer(_ request: AppRequest) async throws -> ControlReply {
        var reply = ControlReply()
        switch request {
        case .run(let launch):
            let session = try decode(AppSession.self, try await agent.request("gui run \(String(decoding: try JSONEncoder().encode(launch), as: UTF8.self))"))
            openHost(for: session)
            _ = try await agent.request("gui wait \(session.id)")
            reply.session = session
        case .windows:
            reply.sessions = try decode([AppSession].self, try await agent.request("gui list"))
        case .stop(let id):
            _ = try await agent.request("gui stop \(id)")
        }
        return reply
    }

    // A session started from a machine shell or a labelled container has no host until it is reported here.
    func watch(idleStop: IdleStop) {
        Task {
            do {
                let connection = try AgentConnections.open()
                let request = Array("gui watch\n".utf8)
                guard request.withUnsafeBytes({ Relay.writeAll(connection, $0) }) else { throw AgentError.notReady }
                let reader = SocketReader(connection)
                while let line = await reader.line() {
                    guard line.hasPrefix("gui "), let sessions = try? decode([AppSession].self, String(line.dropFirst(4))) else { continue }
                    idleStop.guiSessionsRunning(sessions.count)
                    hosted.withLock { $0.formIntersection(sessions.map(\.id)) }
                    for session in sessions where session.isWaitingForHost { openHost(for: session) }
                }
                close(connection)
            } catch {
                log("lost the GUI sessions: \(error)")
            }
        }
    }

    private func openHost(for session: AppSession) {
        guard hosted.withLock({ $0.insert(session.id).inserted }) else { return }
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/open")
        process.arguments = ["-n", "-a", Self.hostApp.path] + (Paths.isInstalledHome ? [] : ["--env", "TUG_HOME=\(Paths.home.path)"])
            + ["--args", "--session", session.id]
        do {
            try process.run()
        } catch {
            log("no window host for \(session.name): \(error)")
        }
    }

    private func decode<T: Decodable>(_ type: T.Type, _ text: String) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(T.self, from: Data(text.utf8))
    }

    private static var hostApp: URL {
        Bundle.main.executableURL!.resolvingSymlinksInPath().deletingLastPathComponent().appending(path: "../Tug Linux App.app").standardized
    }
}
