import AVFoundation
import MCP
import Testing

@testable import Nitrate

/// Waits until the test opens it, then saves.
@MainActor
private final class Gate: JobStep {
    var isOpen = false
    private(set) var log: [String] = []

    func run(_ job: Job, line: JobLine) async throws {
        let name = job.place!.lastPathComponent
        log.append("start \(name)")
        while !isOpen { try await Task.sleep(for: .milliseconds(10)) }
        try await SaveStep().run(job, line: line)
        log.append("end \(name)")
    }
}

@MainActor @Suite(.serialized)
final class JobLineTests {
    private let home = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    private lazy var places = Places(home: home)
    private lazy var library = Library(places: places)
    private lazy var channels = Channels(places: places, youtube: YouTube(places: places))
    /// Where the files go. Nothing else is in it.
    private lazy var folder = places.downloads

    deinit {
        try? FileManager.default.removeItem(at: home)
    }

    /// Makes a video with the test scenes.
    private func makeVideo(_ scene: SceneItem) throws -> UUID {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let video = try library.create(NewVideo(name: "Vending machine", owner: .other, shape: .vertical))
        try FileManager.default.copyItem(
            at: Bundle.module.url(forResource: "Scenes", withExtension: nil)!, to: video.versionFolder(1))
        for (name, place) in VersionFolder.links {
            try FileManager.default.createSymbolicLink(
                atPath: video.versionFolder(1).appending(path: name).path, withDestinationPath: place)
        }
        try library.update(video.id) { ($0.current, $0.versions, $0.status) = (1, [VersionInfo(number: 1)], .ready) }
        try change(video.id, to: scene)
        return video.id
    }

    private func change(_ id: UUID, to scene: SceneItem) throws {
        try Contents(width: 1080, height: 1920, fps: 30, scenes: [scene]).write(to: #require(library.currentFolder(id)))
    }

    private func strip(_ length: Double) -> SceneItem {
        SceneItem(id: "s1", name: "Net", page: "strip.html", length: length)
    }

    /// Lasts so long that a test can do something while it is saved.
    private let long = SceneItem(id: "s1", name: "Net", page: "count.html", length: 60)
    private let broken = SceneItem(id: "s1", name: "Net", page: "count.html", length: 1, values: ["breaks": .number(0)])

    private func place(_ name: String) -> URL { folder.appending(path: name) }

    private var files: [String] {
        get throws { try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() }
    }

    private func length(of name: String) async throws -> Double {
        try await AVURLAsset(url: place(name)).load(.duration).seconds
    }

    private func wait(until done: () -> Bool) async throws {
        let limit = ContinuousClock.now + .seconds(30)
        while !done() {
            try #require(ContinuousClock.now < limit)
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    @Test func savesRunOneAfterTheOther() async throws {
        let video = try makeVideo(strip(0.1))
        let gate = Gate()
        let line = JobLine(places: places, library: library, channels: channels, steps: [.save: gate])
        let names = ["1.mp4", "2.mp4", "3.mp4"]
        for name in names { try line.save(video, to: place(name)) }
        try await wait { !gate.log.isEmpty }
        #expect(line.jobs.map(\.state) == [.making, .waiting, .waiting])
        gate.isOpen = true
        try await wait { line.jobs.isEmpty }
        #expect(gate.log == names.flatMap { ["start \($0)", "end \($0)"] })
        #expect(try files == names)
        #expect(try FileManager.default.contentsOfDirectory(atPath: places.support.appending(path: "jobs").path).isEmpty)
    }

    /// The Mac's save window asks only about a file that is there when the user chooses the place.
    @Test func aSaveReplacesOnlyAFileTheUserWasAskedAbout() async throws {
        let video = try makeVideo(strip(0.1))
        let line = JobLine(places: places, library: library, channels: channels)
        try line.save(video, to: place("1.mp4"))
        try change(video, to: strip(0.2))
        try line.save(video, to: place("1.mp4"))
        try await wait { line.jobs.isEmpty }
        #expect(try files == ["1 2.mp4", "1.mp4"])
        #expect(try await length(of: "1.mp4") == 0.1)

        try line.save(video, to: place("1.mp4"))
        try await wait { line.jobs.isEmpty }
        #expect(try files == ["1 2.mp4", "1.mp4"])
        #expect(try await length(of: "1.mp4") == 0.2)
    }

    @Test func anEditAfterTheSaveIsNotInTheFile() async throws {
        let model = AppModel(places: places)
        library = model.library
        let video = try makeVideo(strip(0.1))
        let editor = Editor(video: video, model: model)
        model.editor = editor
        let session = try #require(editor.session)
        // This one is not on the disk yet.
        session.change { $0.scenes[0].length = 0.2 }
        try model.line.save(video, to: place("1.mp4"))
        session.change { $0.scenes[0].length = 0.5 }
        try session.write()
        try await wait { model.line.jobs.isEmpty }
        #expect(try await length(of: "1.mp4") == 0.2)
    }

    @Test func aCancelledSaveLeavesNothingAndTheNextOneStarts() async throws {
        let video = try makeVideo(long)
        let line = JobLine(places: places, library: library, channels: channels)
        let first = try line.save(video, to: place("1.mp4"))
        try change(video, to: strip(0.1))
        try line.save(video, to: place("2.mp4"))
        try await wait { line.jobs[0].progress > 0 }
        #expect(try files == [".\(first.id.uuidString).mp4"])
        await line.cancel(first.id)
        #expect(line.jobs.map(\.state) == [.making])
        #expect(!FileManager.default.fileExists(atPath: line.folder(of: first).path))
        try await wait { line.jobs.isEmpty }
        #expect(try files == ["2.mp4"])
    }

    @Test func unfinishedSavesAreMadeWhenTheAppOpensAgain() async throws {
        let video = try makeVideo(strip(0.1))
        let ended = JobLine(places: places, library: library, channels: channels, steps: [.save: Gate()])
        let first = try ended.save(video, to: place("1.mp4"))
        try ended.save(video, to: place("2.mp4"))
        try Data("Half a file".utf8).write(to: place(".\(first.id.uuidString).mp4"))

        let gate = Gate()
        gate.isOpen = true
        let line = JobLine(places: places, library: library, channels: channels, steps: [.save: gate])
        #expect(line.jobs.map(\.state) == [.making, .waiting])
        line.resume()
        try await wait { line.jobs.isEmpty }
        #expect(gate.log == ["start 1.mp4", "end 1.mp4", "start 2.mp4", "end 2.mp4"])
        #expect(try files == ["1.mp4", "2.mp4"])
        await ended.cancel(first.id)
    }

    @Test func aNewSaveTakesThePlaceOfAFailedOne() async throws {
        let video = try makeVideo(broken)
        let line = JobLine(places: places, library: library, channels: channels)
        for name in ["1.mp4", "2.mp4"] {
            try line.save(video, to: place(name))
            #expect(line.failed(.save, for: video) == nil)
            try await wait { line.failed(.save, for: video) != nil }
        }
        #expect(line.jobs.count == 1)
        let failed = try #require(line.failed(.save, for: video))
        #expect(failed.reason?.contains("“Net”") == true)
        #expect(try files.isEmpty)

        try change(video, to: strip(0.2))
        try line.retry(failed.id)
        try await wait { line.jobs.isEmpty }
        #expect(try files == ["2.mp4"])
        #expect(try await length(of: "2.mp4") == 0.2)
    }

    @Test(arguments: [(Owner.other, Status.ready, Status.saved), (.channel("UC1"), .posted, .posted)])
    func onlyAVideoForOtherBecomesSaved(owner: Owner, before: Status, after: Status) async throws {
        let id = try makeVideo(strip(0.1))
        try library.update(id) { ($0.owner, $0.status) = (owner, before) }
        let line = JobLine(places: places, library: library, channels: channels)
        try line.save(id, to: place("1.mp4"))
        try await wait { line.jobs.isEmpty }
        let video = try #require(Library(places: places).video(id))
        #expect(video.status == after)
        #expect(video.saved.map(\.place) == [place("1.mp4")])
    }

    @Test func aSaveIntoAFolderThatIsGoneFails() async throws {
        let video = try makeVideo(strip(0.1))
        let line = JobLine(places: places, library: library, channels: channels)
        let job = try line.save(video, to: place("Gone/1.mp4"))
        #expect(await line.outcome(of: job.id) == .failed("The folder “Gone” doesn’t exist."))
        #expect(line.failed(.save, for: video)?.id == job.id)
        #expect(library.video(video)?.status == .ready)
        #expect(library.video(video)?.saved == [])
    }

    @Test func deletingAVideoEndsItsSaves() async throws {
        let model = AppModel(places: places)
        library = model.library
        let deleted = try makeVideo(long)
        let other = try makeVideo(strip(0.1))
        let first = try model.line.save(deleted, to: place("1.mp4"))
        try model.line.save(deleted, to: place("2.mp4"))
        try model.line.save(other, to: place("3.mp4"))
        try await wait { model.line.jobs[0].progress > 0 }
        async let outcome = model.line.outcome(of: first.id)
        try await model.library.delete(deleted)
        #expect(await outcome == .cancelled)
        #expect(model.line.jobs.map(\.video) == [other])
        try await wait { model.line.jobs.isEmpty }
        #expect(try files == ["3.mp4"])
    }

    // MARK: Saving by the agent

    private func saveByAgent(_ video: UUID, _ path: String, _ model: AppModel) async throws -> String {
        let tool = AgentTools.saveVideo(model)
        let arguments = Arguments(values: ["video": .string(video.uuidString), "path": .string(path)])
        guard case .json(let answer) = try await tool.run(arguments, ToolProgress()) else { return "" }
        let fields = try JSONSerialization.jsonObject(with: JSONEncoder().encode(answer)) as? [String: String]
        return fields?["path"] ?? ""
    }

    @Test func theAgentsSecondFileGetsANumber() async throws {
        let model = AppModel(places: places)
        library = model.library
        let video = try makeVideo(strip(0.1))
        let first = try await saveByAgent(video, folder.path, model)
        #expect(first == place("Vending machine.mp4").path)
        #expect(try await saveByAgent(video, first, model) == place("Vending machine 2.mp4").path)
        #expect(try files == ["Vending machine 2.mp4", "Vending machine.mp4"])
    }

    @Test(arguments: ["Gone", "Gone/1.mp4"])
    func theAgentCannotSaveIntoAFolderThatDoesNotExist(path: String) async throws {
        let model = AppModel(places: places)
        library = model.library
        let video = try makeVideo(strip(0.1))
        let problem = await #expect(throws: ToolProblem.self) {
            try await self.saveByAgent(video, self.place(path).path, model)
        }
        #expect(problem?.message == "The folder \(place("Gone").path) does not exist. Nothing was saved.")
        #expect(model.line.jobs.isEmpty)
    }
}
