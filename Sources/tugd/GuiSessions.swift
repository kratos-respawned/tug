import Foundation
import Synchronization
import TugCore

// Linux GUI sessions: the agent reports them, and each one gets a window host, a Tug Linux App process of its own.
final class GuiSessions: Sendable {
    private struct State {
        var hosted: Set<String> = []
        var waiting: [AppSession] = []
        // Android app ids, as "<session>/<app id>", given a host of their own; kept while the app has a window, so a
        // host the user quit is not opened again.
        var claiming: Set<String> = []
        // While a launcher starts its app, the waiting sessions of the watch may include the one it will host itself.
        var launching = 0
    }

    private let agent: GuestAgent
    private let shims: AppShims
    private let state = Mutex(State())

    init(agent: GuestAgent, shims: AppShims) {
        self.agent = agent
        self.shims = shims
    }

    func answer(_ request: AppRequest) async throws -> ControlReply {
        var reply = ControlReply()
        switch request {
        case .run(let launch):
            let session = try decode(AppSession.self, try await agent.request("gui run \(String(decoding: try JSONEncoder().encode(launch), as: UTF8.self))"))
            if state.withLock({ $0.hosted.insert(session.id).inserted }) { openHost(for: session) }
            _ = try await agent.request("gui wait \(session.id)")
            reply.session = session
        case .launch(let machine, let desktop, let x11Scale):
            let session = try await launch(machine: machine, desktop: desktop, x11Scale: x11Scale)
            // The launcher is the window host, and shows a failure to start in its alert.
            _ = try await agent.request("gui wait \(session.id)")
            reply.session = session
        case .windows:
            reply.sessions = try decode([AppSession].self, try await agent.request("gui list"))
        case .stop(let id):
            _ = try await agent.request("gui stop \(id)")
        }
        return reply
    }

    private func launch(machine: String, desktop: String, x11Scale: String?) async throws -> AppSession {
        state.withLock { $0.launching += 1 }
        defer {
            state.withLock { $0.launching -= 1 }
            openWaitingHosts()
        }
        let request = String(decoding: try JSONEncoder().encode(["machine": machine, "desktop": desktop, "x11Scale": x11Scale]), as: UTF8.self)
        let session = try decode(AppSession.self, try await agent.request("gui run \(request)"))
        state.withLock { _ = $0.hosted.insert(session.id) }
        return session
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
                    let unclaimed = state.withLock { state in
                        state.hosted.formIntersection(sessions.map(\.id))
                        state.waiting = sessions.filter { $0.isWaitingForHost && $0.android == nil }
                        return Self.unclaimedApps(in: sessions, claiming: &state.claiming)
                    }
                    openWaitingHosts()
                    for (session, appId) in unclaimed { openHost(for: session, claim: appId) }
                }
                close(connection)
            } catch {
                log("lost the GUI sessions: \(error)")
            }
        }
    }

    private func openWaitingHosts() {
        let opening = state.withLock { state in
            state.launching > 0 ? [] : state.waiting.filter { state.hosted.insert($0.id).inserted }
        }
        for session in opening { openHost(for: session) }
    }

    // Each Android app's windows get a host of their own, so each app has its own Dock icon.
    private static func unclaimedApps(in sessions: [AppSession], claiming: inout Set<String>) -> [(AppSession, String)] {
        var shown: Set<String> = []
        var unclaimed: [(AppSession, String)] = []
        for session in sessions where session.android != nil {
            for appId in Set(session.windows.compactMap(\.appId)) where appId.hasPrefix("waydroid.") {
                let key = "\(session.id)/\(appId)"
                shown.insert(key)
                if !(session.claims ?? []).contains(appId) && claiming.insert(key).inserted { unclaimed.append((session, appId)) }
            }
        }
        claiming.formIntersection(shown)
        return unclaimed
    }

    // In the app's own launcher when it has one, so its windows sit under that app's Dock icon.
    private func openHost(for session: AppSession, claim: String? = nil) {
        // Tests drive hosts on a hidden display, so a hand-started tugd can leave opening them to the tester.
        if !Paths.isInstalledHome && ProcessInfo.processInfo.environment["TUG_NO_WINDOW_HOSTS"] == "1" {
            log("window host for \(session.name) left to the tester: --session \(session.id)")
            return
        }
        let app = (session.machine ?? session.android).flatMap { shims.launcher(machine: $0, appId: claim ?? session.appId) } ?? Self.hostApp
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/open")
        process.arguments = ["-n", "-a", app.path] + (Paths.isInstalledHome ? [] : ["--env", "TUG_HOME=\(Paths.home.path)"])
            + ["--args", "--session", session.id] + (claim.map { ["--claim", $0] } ?? [])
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

    static var hostApp: URL {
        Bundle.main.executableURL!.resolvingSymlinksInPath().deletingLastPathComponent().appending(path: "../Tug Linux App.app").standardized
    }
}
