import Foundation
import MCP
import Testing

@testable import Nitrate

@MainActor
final class IdentityTests {
    private let home = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    private let id = "UCmadeup-kettle"
    private let model: AppModel

    /// As the app has it after a start, with one channel and without a key.
    init() throws {
        let places = Places(home: home)
        try FileManager.default.createDirectory(at: places.support, withIntermediateDirectories: true)
        try JSONFile.write(
            ["channels": [Channel(id: id, name: "The Quiet Kettle", handle: "@quietkettle", picture: "")]],
            to: places.support.appending(path: "channels.json"))
        model = AppModel(places: places)
    }

    deinit {
        try? FileManager.default.removeItem(at: home)
    }

    private var identity: Identity? { model.channels.channel(id)?.identity }

    private func update(_ fields: [String: Value]) async throws {
        let tool = try #require(AgentTools.all(model).first { $0.name == "update_identity" })
        let arguments = fields.merging(["channel": "@quietkettle"]) { $1 }
        _ = try await tool.run(Arguments(values: arguments), ToolProgress())
    }

    @Test(arguments: ["", "  \n "])
    func anIdentityWithoutAboutIsNotSaved(about: String) {
        #expect(throws: IdentityProblem.noAbout) {
            try model.channels.setIdentity(Identity(about: about, vibe: "calm"), for: id)
        }
        #expect(identity == nil)
    }

    @Test func anIdentityFollowsItsStylesAndKeepsARemovedOne() throws {
        let style = try model.styles.add(name: "Paper collage", line: "Cut paper.")
        let styles = ["paper COLLAGE", "8-bit"].reduce([]) { model.styles.adding($1, to: $0) }
        try model.channels.setIdentity(Identity(about: "How kettles work.", styles: styles), for: id)
        func shown() -> [Style] { identity?.styles.map(model.styles.resolve) ?? [] }

        try model.styles.change(style.id, name: "Collage", line: "Torn paper.", picture: nil)
        #expect(shown().map(\.name) == ["Collage", "8-bit"])
        #expect(shown().first?.line == "Torn paper.")

        try model.styles.remove(style.id)
        #expect(shown().map(\.name) == ["Collage", "8-bit"])
        #expect(shown().first?.line == "Torn paper.")
    }

    @Test func theAgentKeepsToTheRulesOfAnIdentity() async throws {
        await #expect(throws: ToolProblem.self) { try await self.update(["vibe": "calm"]) }
        #expect(identity == nil)

        try await update(["about": "How kettles work.", "vibe": "calm", "usual_kind": "short", "language": "Urdu"])
        let first = try #require(identity)
        #expect(first == Identity(about: "How kettles work.", vibe: "calm", language: "ur", usualKind: .short))

        for field in ["about", "language"] {
            await #expect(throws: ToolProblem.self) { try await self.update([field: " ", "vibe": "loud"]) }
        }
        await #expect(throws: ToolProblem.self) { try await self.update(["voice": "Pebble", "vibe": "loud"]) }
        #expect(identity == first)

        try await update(["voice": "no voice", "usual_kind": ""])
        #expect(identity == Identity(about: "How kettles work.", vibe: "calm", language: "ur", voice: .noVoice))
    }
}
