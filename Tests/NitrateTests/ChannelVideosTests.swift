import Foundation
import MCP
import StandIn
import Testing

@testable import Nitrate

@MainActor @Suite(.serialized)
final class ChannelVideosTests {
    private let home = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    private let google = StandIn()
    private let kettle = Owner.channel("UCmadeup-kettle")
    private let model: AppModel

    /// As the app has it after a start, with a channel, a removed one, and without a key.
    init() async throws {
        var places = Places(home: home)
        places.google = try await google.start()
        try FileManager.default.createDirectory(at: places.support, withIntermediateDirectories: true)
        try JSONFile.write(
            [
                "channels": [
                    Channel(id: "UCmadeup-kettle", name: "The Quiet Kettle", handle: "@quietkettle", picture: ""),
                    Channel(id: "UCmadeup-moth", name: "Moth Hour", handle: "@mothhour", picture: "", status: .removed),
                ]
            ], to: places.support.appending(path: "channels.json"))
        model = AppModel(places: places)
    }

    deinit {
        google.stop()
        try? FileManager.default.removeItem(at: home)
    }

    @discardableResult
    private func call(_ name: String, _ arguments: [String: Value]) async throws -> String {
        let tool = try #require(AgentTools.all(model).first { $0.name == name })
        return switch try await tool.run(Arguments(values: arguments), ToolProgress()) {
        case .text(let text): text
        case .json(let value): String(decoding: try JSONEncoder.forAgents.encode(value), as: UTF8.self)
        case .picture(_, let text): text
        }
    }

    private func video(for owner: Owner = .other, _ shape: Shape = .vertical, status: Status = .notMade) throws -> UUID {
        let kind = owner == .other ? nil : shape.kind
        let id = try model.library.create(NewVideo(name: "Why kettles sing", owner: owner, kind: kind, shape: shape)).id
        try model.library.update(id) {
            $0.status = status
            if status != .notMade { $0.current = 1 }
        }
        return id
    }

    @Test(arguments: [(Shape.vertical, Kind.short), (.horizontal, .normal)])
    func aMadeVideoGetsTheKindOfItsShapeOnAChannel(shape: Shape, kind: Kind) throws {
        let id = try video(shape, status: .ready)
        try model.library.move(id, to: kettle)
        #expect(model.library.video(id)?.owner == kettle)
        #expect(model.library.video(id)?.kind == kind)

        try model.library.move(id, to: .other)
        #expect(model.library.video(id)?.owner == .other)
        #expect(model.library.video(id)?.kind == nil)
        #expect(model.library.video(id)?.shape == shape)
        #expect(model.library.video(id)?.status == .ready)
    }

    @Test func theUsualKindIsTakenUnlessOneIsGiven() async throws {
        try model.channels.setIdentity(Identity(about: "How kettles work.", usualKind: .normal), for: "UCmadeup-kettle")
        try await call("create_video", ["name": "Steam", "for": "@quietkettle"])
        try await call("create_video", ["name": "Lids", "for": "The Quiet Kettle", "kind": "short"])
        let videos = Dictionary(uniqueKeysWithValues: model.library.videos.map { ($0.name, $0) })
        #expect(videos.values.allSatisfy { $0.owner == kettle })
        #expect(videos["Steam"]?.kind == .normal)
        #expect(videos["Steam"]?.shape == .horizontal)
        #expect(videos["Lids"]?.kind == .short)
        #expect(videos["Lids"]?.shape == .vertical)
    }

    @Test func aPostedVideoCannotBeMoved() async throws {
        let id = try video(for: kettle, status: .posted)
        let before = model.library.video(id)
        let reason = "You can’t move a video once it’s been posted."
        #expect(throws: Library.Problem.cannotMove(reason)) { try model.library.move(id, to: .other) }
        let problem = await #expect(throws: ToolProblem.self) {
            try await self.call("update_video", ["video": .string(id.uuidString), "for": "Other", "name": "Steam"])
        }
        #expect(problem?.message == "\(reason) Nothing was changed.")
        #expect(model.library.video(id) == before)
    }

    @Test func aSavedVideoIsReadyOnAChannel() throws {
        let id = try video(status: .saved)
        try model.library.move(id, to: kettle)
        #expect(model.library.video(id)?.status == .ready)
    }

    @Test func withoutAnyKindTheAgentHasToAskTheUser() async throws {
        try model.channels.setIdentity(Identity(about: "How kettles work."), for: "UCmadeup-kettle")
        let problem = await #expect(throws: ToolProblem.self) {
            try await self.call("create_video", ["name": "Steam", "for": "@quietkettle"])
        }
        #expect(problem?.message.contains("Ask the user") == true)
        #expect(model.library.videos.isEmpty)
    }

    @Test func aRemovedChannelGetsNoVideo() async throws {
        let id = try video()
        for (tool, arguments) in [
            ("create_video", ["name": "Wings", "for": "@mothhour", "kind": "short"]),
            ("update_video", ["video": .string(id.uuidString), "for": "@mothhour"]),
        ] as [(String, [String: Value])] {
            let problem = await #expect(throws: ToolProblem.self) { try await self.call(tool, arguments) }
            #expect(problem?.message.contains("was removed from Nitrate") == true)
        }
        #expect(model.library.videos.map(\.owner) == [.other])
    }

    @Test func onlyAPublicVideoGetsADate() async throws {
        let id = try video(for: kettle)
        try model.library.setForm(id) { $0.visibility = .private }
        let before = model.library.video(id)
        let date = "2100-01-31T18:00"
        let problem = await #expect(throws: ToolProblem.self) {
            try await self.call(
                "update_post",
                ["video": .string(id.uuidString), "title": "Steam", "visibility": "unlisted", "when": .string(date)])
        }
        #expect(problem?.message.contains("Only a public video can have a date") == true)
        #expect(model.library.video(id) == before)

        try await call("update_post", ["video": .string(id.uuidString), "when": .string(date)])
        let form = model.library.video(id)?.form
        #expect(form?.visibility == .public)
        #expect(form?.when?.date?.formatted(Date.ISO8601FormatStyle(timeZone: .current)).hasPrefix(date) == true)
    }

    @Test func aVoiceOverGoesByTheIdentity() async throws {
        try await model.models.enter("a key for the tests")
        let id = try video(for: kettle)
        func identify(_ voice: VoiceChoice?) throws {
            try model.channels.setIdentity(
                Identity(about: "How kettles work.", language: "ur", voice: voice), for: "UCmadeup-kettle")
        }
        func speak(_ more: [String: Value] = [:]) async throws {
            let arguments: [String: Value] = ["video": .string(id.uuidString), "name": "Voice", "text": "Listen."]
            try await call("make_voice_over", arguments.merging(more) { $1 })
        }
        /// The voices and languages Google was asked for.
        func asked() throws -> [[String: String]] {
            struct Order: Decodable {
                struct Settings: Decodable { let speech_config: [[String: String]] }
                let generation_config: Settings
            }
            return try google.requests.filter { $0.method == "POST" }
                .flatMap { try JSONDecoder().decode(Order.self, from: $0.body).generation_config.speech_config }
        }

        try identify(.voice(id: "voice_pebble", name: "Pebble"))
        try await speak()
        try await speak(["voice": "Fola", "language": "en-GB"])
        var expected = [["voice": "voice_pebble", "language": "ur"], ["voice": "Fola", "language": "en-GB"]]
        #expect(try asked() == expected)

        try identify(nil)
        let empty = await #expect(throws: ToolProblem.self) { try await speak() }
        #expect(empty?.message.contains("Choose one from list_voices") == true)

        try identify(.noVoice)
        for arguments in [[:], ["voice": "Fola"], ["voice": "Fola", "user_asked": false]] as [[String: Value]] {
            let refusal = await #expect(throws: ToolProblem.self) { try await speak(arguments) }
            #expect(refusal?.message.contains("says \"no voice\"") == true)
        }
        await #expect(throws: ToolProblem.self) { try await speak(["user_asked": true]) }
        #expect(try asked() == expected)

        try await speak(["voice": "Fola", "user_asked": true])
        expected.append(["voice": "Fola", "language": "ur"])
        #expect(try asked() == expected)
    }
}
