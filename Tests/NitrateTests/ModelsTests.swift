import Foundation
import StandIn
import Testing

@testable import Nitrate

@MainActor
final class ModelsTests {
    private let home = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    private let google = StandIn()

    deinit {
        google.stop()
        try? FileManager.default.removeItem(at: home)
    }

    /// As the app has them after a start.
    private func models(at address: URL) -> Models {
        var places = Places(home: home)
        places.google = address
        return Models(places: places)
    }

    private func models(listed: [String]) async throws -> Models {
        google.behavior.models = listed
        let models = try await models(at: google.start())
        try await models.enter("a key for the tests")
        return models
    }

    @Test func aRefusedKeyLeavesTheOneFromBefore() async throws {
        google.behavior.refuses = ["wrong-key-5678"]
        let address = try await google.start()
        let models = models(at: address)
        try await models.enter(" right-key-1234\n")
        await #expect(throws: GoogleProblem.self) { try await models.enter("wrong-key-5678") }
        #expect(models.ending == "1234")
        #expect(models.keyState == .works)

        await self.models(at: address).refresh()
        #expect(google.requests.map { $0.headers["x-goog-api-key"] } == ["right-key-1234", "wrong-key-5678", "right-key-1234"])
    }

    @Test func aKeyThatCouldNotBeCheckedIsTakenAndMarked() async throws {
        google.behavior.breaksOff = true
        let address = try await google.start()
        try await models(at: address).enter("right-key-1234")

        let models = models(at: address)
        #expect(models.ending == "1234")
        #expect(models.keyState == .unchecked)
        google.behavior.breaksOff = false
        await models.load()
        #expect(models.keyState == .works)
    }

    @Test(arguments: [
        ("a-banana", .pictures), ("a-gemini-image", .pictures), ("an-omni", .clips), ("a-veo", .clips),
        ("a-gemini-tts", .voiceOver), ("a-lyria", .music), ("a-gemini-transcribe", .wordTimes), ("a-gemini", .writing),
        ("a-gemini-embedding", nil), ("a-gemini-live", nil), ("a-gemini-audio", nil), ("a-gemini-robotics", nil),
        ("a-gemini-transcribe-live", nil), ("another", nil),
    ] as [(String, ModelKind?)])
    func wordsInANameSayTheKind(name: String, kind: ModelKind?) {
        #expect(ModelKind.allCases.filter { $0.includes(name) } == [kind].compactMap { $0 })
    }

    @Test func theNewestIsTheHighestNumberThatIsNoPreview() {
        #expect(ModelKind.music.newest(of: ["lyria-a", "lyria-3.8", "lyria-3.10", "lyria-3.9"]) == "lyria-3.10")
        #expect(ModelKind.music.newest(of: ["lyria-3.8", "lyria-4-preview", "lyria-5-exp"]) == "lyria-3.8")
        #expect(ModelKind.music.newest(of: ["lyria-3", "lyria-4-b", "lyria-4-a", "lyria-4.0"]) == "lyria-4-b")
    }

    /// The number in front is that of the family it was made from.
    @Test func aModelsOwnNumberIsNewerThanThatOfItsFamily() {
        #expect(ModelKind.pictures.newest(of: ["a-8.1-image", "a-banana-2.1", "a-banana-3", "a-9-image-001"]) == "a-banana-3")
        #expect(ModelKind.wordTimes.newest(of: ["a-8.5-transcribe-live", "a-8.5-transcribe", "a-transcribe-1"]) == "a-transcribe-1")
        #expect(ModelKind.voiceOver.newest(of: ["a-8.1-tts", "a-8.2-flash-tts"]) == "a-8.2-flash-tts")
    }

    @Test func allPagesAreReadAndKeptForAStartWithoutInternet() async throws {
        google.behavior.pageSize = 2
        let first = try await models(listed: ["lyria-1", "lyria-2", "lyria-9", "lyria-3"])
        #expect(first.model(for: .music) == "lyria-9")

        google.behavior.breaksOff = true
        let second = try await models(at: google.start())
        await second.load()
        #expect(second.failure != nil)
        #expect(second.model(for: .music) == "lyria-9")
    }

    @Test func aKindWithOnlyPreviewsHasNoModel() async throws {
        let models = try await models(listed: ["lyria-4-preview", "veo-2"])
        #expect(models.model(for: .music) == nil)
        #expect(models.why(.music) != nil)
        #expect(models.why(.clips) == nil)
    }

    @Test func aChosenModelThatIsGoneIsReplacedByTheNewest() async throws {
        let models = try await models(listed: ["lyria-1", "lyria-2", "lyria-3"])
        models.choose("lyria-1", for: .music)
        #expect(models.model(for: .music) == "lyria-1")
        #expect(models.gone(.music) == nil)

        google.behavior.models = ["lyria-2", "lyria-3"]
        await models.refresh()
        #expect(models.model(for: .music) == "lyria-3")
        #expect(models.gone(.music) == "lyria-1")
    }
}
