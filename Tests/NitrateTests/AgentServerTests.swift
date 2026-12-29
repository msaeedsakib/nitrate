import Foundation
import LocalHTTP
import Testing

@testable import Nitrate

@MainActor
struct AgentServerTests {
    private func call(_ method: String, _ parameters: String = "{}", headers: [String: String] = [:]) -> Request {
        Request(
            method: "POST", path: "/mcp",
            headers: [
                "host": "127.0.0.1:47823", "content-type": "application/json",
                "accept": "application/json, text/event-stream", "mcp-protocol-version": "2025-11-25",
            ].merging(headers) { $1 },
            body: Data(#"{"jsonrpc":"2.0","id":1,"method":"\#(method)","params":\#(parameters)}"#.utf8))
    }

    @Test func onlyProgramsOnThisMacAreAnswered() async throws {
        let server = AgentServer(port: 47823)
        try await server.offer([])
        func status(_ headers: [String: String]) async -> Int {
            await server.answer(call("tools/list", headers: headers)).status
        }
        #expect(await status(["host": "127.0.0.1:47823"]) == 200)
        #expect(await status(["host": "localhost:47823"]) == 200)
        #expect(await status(["origin": "http://localhost:47823"]) == 200)
        #expect(await status(["origin": "https://example.com"]) == 403)
        #expect(await status(["origin": "http://localhost:3000"]) == 403)
        #expect(await status(["origin": "null"]) == 403)
        #expect(await status(["host": "example.com:47823"]) == 403)
        #expect(await status(["host": "127.0.0.1:80"]) == 403)
    }

    @Test func aToolThatReportsNothingStillSendsProgress() async throws {
        let server = AgentServer(port: 47823, reportsEvery: .milliseconds(20))
        try await server.offer([
            AgentTool(name: "wait", description: "Waits", input: ["type": "object"]) { _, _ in
                try await Task.sleep(for: .milliseconds(300))
                return .text("Waited")
            }
        ])
        let answer = await server.answer(call("tools/call", #"{"name":"wait","_meta":{"progressToken":"a"}}"#))
        guard case .parts(let parts) = answer.body else {
            Issue.record("There was no progress")
            return
        }
        var events: [String] = []
        for try await part in parts { events.append(String(decoding: part, as: UTF8.self)) }
        #expect(events.count { $0.contains("notifications/progress") } >= 2)
        #expect(events.last?.contains("Waited") == true)
    }
}
