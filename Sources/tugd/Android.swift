import Foundation
import TugCore

enum Android {
    static func answer(_ request: AndroidRequest, agent: GuestAgent) async throws -> ControlReply {
        if case .shell = request { throw AgentError.refused("a shell is relayed, not answered") }
        var reply = ControlReply()
        let answer = try await agent.request((["android"] + request.agentWords).joined(separator: " "))
        switch request {
        case .list: reply.androids = try JSONDecoder().decode([AndroidInfo].self, from: Data(answer.utf8))
        case .start: reply.android = try JSONDecoder().decode(AndroidInfo.self, from: Data(answer.utf8))
        case .push, .view, .install: reply.notes = [answer]
        case .delete: reply.notes = try JSONDecoder().decode([String].self, from: Data(answer.utf8))
        case .open:
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            reply.session = try decoder.decode(AppSession.self, from: Data(answer.utf8))
        case .stop, .freeze, .thaw, .shell: break
        }
        return reply
    }

    static func list(agent: GuestAgent) async throws -> [AndroidInfo] {
        try JSONDecoder().decode([AndroidInfo].self, from: Data(try await agent.request("android list").utf8))
    }
}
