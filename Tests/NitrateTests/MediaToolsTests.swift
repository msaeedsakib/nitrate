import AVFoundation
import MCP
import StandIn
import Testing

@testable import Nitrate

@MainActor @Suite(.serialized)
final class MediaToolsTests {
    private let home = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    private let google = StandIn()
    private var places: Places

    init() async throws {
        places = Places(home: home)
        places.google = try await google.start()
    }

    deinit {
        google.stop()
        try? FileManager.default.removeItem(at: home)
    }

    /// The app after a start, with a key.
    private func start() async throws -> AppModel {
        let model = AppModel(places: places)
        try await model.models.enter("a key for the tests")
        model.media.asksEvery = .milliseconds(20)
        return model
    }

    private func video(_ name: String, in model: AppModel) throws -> Video {
        try model.library.create(NewVideo(name: name, owner: .other, shape: .vertical))
    }

    private func call(_ name: String, _ arguments: [String: Value], in model: AppModel) async throws {
        let tool = try #require(AgentTools.all(model).first { $0.name == name })
        _ = try await tool.run(Arguments(values: arguments), ToolProgress())
    }

    private func media(of video: Video) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: video.folder.appending(path: "media").path).sorted()
    }

    /// The bodies of the requests that had something made.
    private var orders: [String] {
        google.requests.filter { $0.method == "POST" }.map { String(decoding: $0.body, as: UTF8.self) }
    }

    @Test func aFailureInTheBackgroundGivesGooglesReasonAndNoFile() async throws {
        google.behavior.givesUp = "Request blocked due to safety violations."
        let model = try await start()
        let video = try video("Vending machine", in: model)
        let problem = await #expect(throws: GoogleProblem.self) {
            try await self.call(
                "make_clip",
                [
                    "video": .string(video.id.uuidString), "name": "Coin", "description": "A coin drops.", "seconds": 3,
                    "shape": "vertical",
                ], in: model)
        }
        #expect(problem?.localizedDescription == "Request blocked due to safety violations.")
        #expect(try media(of: video) == [])
        #expect(model.media.jobs == [])
    }

    @Test(arguments: [("make_clip", 3...15), ("extend_clip", 3...10), ("make_music", 30...300)])
    func aLengthOutsideTheLimitsIsNotSent(tool: String, limits: ClosedRange<Int>) async throws {
        let model = try await start()
        let video = try video("Vending machine", in: model)
        let clip = video.folder.appending(path: "files/Coin.mp4")
        try await StandIn.clip(seconds: 3).write(to: clip)
        func make(_ seconds: Int) async throws {
            try await call(
                tool,
                [
                    "video": .string(video.id.uuidString), "clip": .string(clip.path), "name": "Coin", "description": "A coin.",
                    "seconds": .int(seconds), "shape": "vertical", "singing": false,
                ], in: model)
        }
        for seconds in [limits.lowerBound - 1, limits.upperBound + 1] {
            let problem = await #expect(throws: ToolProblem.self) { try await make(seconds) }
            #expect(problem?.message.contains("\(limits.lowerBound) to \(limits.upperBound)") == true)
        }
        #expect(orders == [])
        for seconds in [limits.lowerBound, limits.upperBound] { try await make(seconds) }
        #expect(orders.count == 2)
    }

    @Test func anExtendedClipIsAtMostThirtySecondsLong() async throws {
        let model = try await start()
        let video = try video("Vending machine", in: model)
        let clip = video.folder.appending(path: "media/Coin.mp4")
        try await StandIn.clip(seconds: 25).write(to: clip)
        func extend(by seconds: Int) async throws {
            try await call(
                "extend_clip", ["clip": .string(clip.path), "description": "It rolls on.", "seconds": .int(seconds)], in: model)
        }
        let problem = await #expect(throws: ToolProblem.self) { try await extend(by: 6) }
        #expect(problem?.message.contains("3 to 5") == true)
        #expect(orders == [])
        try await extend(by: 5)
        #expect(orders.count == 1)
        #expect(try media(of: video) == ["Coin 2.mp4", "Coin.mp4"])
    }

    @Test(arguments: [30, 44, 45])
    func shortMusicIsCutOutOfFortyFiveSeconds(seconds: Int) async throws {
        let model = try await start()
        let video = try video("Vending machine", in: model)
        try await call(
            "make_music",
            [
                "video": .string(video.id.uuidString), "name": "Tune", "description": "Playful.", "seconds": .int(seconds),
                "singing": false,
            ], in: model)
        #expect(orders.count == 1)
        #expect(orders.first?.contains("45 seconds") == true)

        let samples = try await samples(of: AVURLAsset(url: video.folder.appending(path: "media/Tune.wav")))
        #expect(samples.count == seconds * 48000)
        func loudness(from start: Double, to end: Double) -> Float {
            samples[Int((Double(seconds) - start) * 48000)..<Int((Double(seconds) - end) * 48000)].map(abs).max()!
        }
        let whole = loudness(from: 5, to: 4)
        #expect(abs(loudness(from: 0.6, to: 0.5) - whole) < 0.01)
        if seconds == 45 {
            #expect(abs(loudness(from: 0.1, to: 0) - whole) < 0.01)
        } else {
            #expect(abs(loudness(from: 0.26, to: 0.24) / whole - 0.5) < 0.05)
            #expect(loudness(from: 0.001, to: 0) < 0.001)
        }
    }

    @Test func aClipThatWasBeingMadeIsSavedAfterANewStart() async throws {
        google.behavior.takes = .seconds(3600)
        let first = try await start()
        // It does not ask again, as if it was quit.
        first.media.asksEvery = .seconds(3600)
        let kept = try video("Vending machine", in: first)
        let deleted = try video("Vault", in: first)
        for video in [kept, deleted] {
            Task {
                try? await call(
                    "make_clip",
                    [
                        "video": .string(video.id.uuidString), "name": "Coin", "description": "A coin drops.", "seconds": 3,
                        "shape": "vertical",
                    ], in: first)
            }
        }
        while google.requests.count(where: { $0.path.hasPrefix("/v1beta/interactions/") }) < 2 {
            try await Task.sleep(for: .milliseconds(20))
        }
        try await first.library.delete(deleted.id)
        google.behavior.takes = .zero

        for _ in 1...2 {
            let model = try await start()
            model.media.resume()
            while model.media.jobs != [] { try await Task.sleep(for: .milliseconds(20)) }
            #expect(try media(of: kept) == ["Coin.mp4"])
        }
        #expect(!FileManager.default.fileExists(atPath: deleted.folder.path))
    }
}
