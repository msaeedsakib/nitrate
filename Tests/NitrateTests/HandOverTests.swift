import Foundation
import MCP
import Testing

@testable import Nitrate

@MainActor @Suite(.serialized)
struct HandOverCheckTests {
    private let video: TestVideo

    init() throws {
        video = try TestVideo()
    }

    /// Writes a page, whose script is given, next to the test scenes.
    private func write(_ page: String, _ script: String) throws {
        let page = video.version.appending(path: page)
        try Data("<!doctype html><meta charset=\"utf-8\"><body><script>\n\(script)\n</script>".utf8).write(to: page)
    }

    private func problems(
        _ scenes: [SceneItem], sounds: [Sound] = [], captions: [Caption] = [], captionsPage: String? = nil,
        openLimit: Duration = .seconds(15), drawLimit: Duration = .seconds(10)
    ) async throws -> [String] {
        try Contents(
            width: 1080, height: 1920, fps: 30, scenes: scenes, sounds: sounds, captions: captions,
            captionsPage: captionsPage
        ).write(to: video.version)
        return await HandOver.check(
            folder: video.version,
            video: Video(name: "Test", owner: .other, shape: .vertical, request: "", folder: video.folder),
            progress: ToolProgress(), openLimit: openLimit, drawLimit: drawLimit
        ).problems
    }

    private let works = SceneItem(name: "Works", page: "count.html", length: 2)

    @Test func aPictureThatChangesByItselfIsReported() async throws {
        try write(
            "random.html",
            "window.scene = { draw(t) { document.body.style.background = t < 1 ? '#000' : `rgb(${Math.random() * 255} 0 0)` } }")
        let problems = try await problems([works, SceneItem(name: "Dice", page: "random.html", length: 2)])
        #expect(
            problems == [
                "scene \"Dice\", at 1, 1.467, 1.967 s: It gives another picture when it is drawn again. The same `t` must "
                    + "always give the same picture."
            ])
    }

    @Test func aSceneThatIsNeverReadyIsReported() async throws {
        try write("nothing.html", "const scene = {}")
        let problems = try await problems(
            [SceneItem(name: "Silent", page: "nothing.html", length: 2), works], openLimit: .seconds(2))
        #expect(
            problems == [
                "scene \"Silent\": The page was not ready within 2 seconds. It has to set `window.scene` when everything has "
                    + "loaded."
            ])
    }

    @Test func aDrawThatNeverEndsIsReported() async throws {
        try write("endless.html", "window.scene = { draw(t) { while (t >= 1) {} } }")
        let problems = try await problems(
            [SceneItem(name: "Loop", page: "endless.html", length: 2), works], drawLimit: .seconds(2))
        #expect(problems == ["scene \"Loop\", at 1 s: `draw` did not end within 2 seconds."])
    }

    /// The caption shows at none of the five moments every page is drawn at.
    @Test func aCaptionsPageThatBreaksOnlyWithACaptionIsReported() async throws {
        try write(
            "breaking.html",
            """
            let captions = []
            window.scene = {
              set(name, value) { if (name === 'captions') captions = value },
              draw(t) { if (captions.some(({ from, to }) => from <= t && t < to)) throw new Error('No room.') }
            }
            """)
        let problems = try await problems(
            [works], captions: [Caption(text: "A caption", scene: "Works", from: 0.1, to: 0.3)], captionsPage: "breaking.html")
        #expect(problems.count == 1)
        #expect(problems.first?.hasPrefix("captions page, at 0.2 s: Error: No room.") == true)
    }

    @Test func aLibraryFromTheInternetIsReported() async throws {
        try write(
            "library.html",
            """
            const library = document.createElement('script')
            library.src = 'https://nowhere.invalid/three.js'
            document.body.append(library)
            window.scene = {}
            """)
        let problems = try await problems([SceneItem(name: "3D", page: "library.html", length: 2)])
        #expect(
            problems == [
                "scene \"3D\": It tried to load https://nowhere.invalid/three.js. Nothing is loaded from the internet."
            ])
    }

    @Test func everythingBrokenIsInOneAnswer() async throws {
        let problems = try await problems(
            [works, SceneItem(name: "Breaks", page: "count.html", length: 2, values: ["breaks": .number(1.5)])],
            sounds: [Sound(name: "Coin", file: "sounds/coin.wav", at: 0)])
        #expect(problems.count == 2)
        #expect(problems.first == "sound \"Coin\": sounds/coin.wav does not exist.")
        #expect(problems.last?.hasPrefix("scene \"Breaks\", at 1.967 s: Error: It broke.") == true)
    }
}

@MainActor @Suite(.serialized)
final class HandOverTests {
    private let home = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    private lazy var places = Places(home: home)
    private lazy var model = AppModel(places: places)

    deinit {
        try? FileManager.default.removeItem(at: home)
    }

    /// A new video whose working folder has two scenes, a sound and a caption.
    private func makeWork(breaks: Double? = nil) throws -> (id: UUID, folder: URL) {
        let id = try model.library.create(NewVideo(name: "Vending machine", owner: .other, shape: .vertical)).id
        let folder = try model.library.startWork(id)
        let scenes = try TestVideo()
        try scenes.makeSound("coin", [Float](repeating: 0.1, count: 48000))
        for name in ["count.html", "blocks.css", "blocks.js", "files/coin.wav"] {
            let file = folder.appending(path: URL(filePath: name).lastPathComponent)
            try FileManager.default.copyItem(at: scenes.version.appending(path: name), to: file)
        }
        try Contents(
            width: 1080, height: 1920, fps: 30,
            scenes: [
                SceneItem(name: "Press", page: "count.html", length: 1),
                SceneItem(name: "Net", page: "count.html", length: 1, values: breaks.map { ["breaks": .number($0)] } ?? [:]),
            ],
            sounds: [Sound(name: "Coin", file: "coin.wav", scene: "Press", at: 0)],
            captions: [Caption(text: "You press B4.", scene: "Press", from: 0, to: 1)]
        ).write(to: folder)
        return (id, folder)
    }

    @discardableResult
    private func handOver(_ id: UUID, _ folder: URL) async throws -> String {
        let tool = try #require(AgentTools.all(model).first { $0.name == "hand_over" })
        let answer = try await tool.run(
            Arguments(values: ["video": .string(id.uuidString), "folder": .string(folder.path)]), ToolProgress())
        return if case .text(let text) = answer { text } else { "" }
    }

    @Test func aGoodHandOverMakesTheFirstVersion() async throws {
        let (id, folder) = try makeWork()
        let handedOver = try Contents.read(folder)
        try await handOver(id, folder)

        let video = try #require(Library(places: places).video(id))
        #expect(video.status == .ready)
        #expect(video.current == 1)
        #expect(video.versions == [VersionInfo(number: 1)])

        let version = video.folder.appending(path: "versions/1")
        var contents = try Contents.read(version)
        let ids = contents.scenes.map(\.id) + contents.sounds.map(\.id) + contents.captions.map(\.id)
        #expect(Set(ids).count == 4)
        #expect(!ids.contains(""))
        for index in contents.scenes.indices { contents.scenes[index].id = "" }
        contents.sounds[0].id = ""
        contents.captions[0].id = ""
        #expect(contents == handedOver)
        #expect(FileManager.default.contentsEqual(
            atPath: version.appending(path: "count.html").path, andPath: folder.appending(path: "count.html").path))
    }

    @Test(arguments: [0, 1])
    func aShortLongerThanThreeMinutesIsTakenInWithAWord(extraFrames: Int) async throws {
        let (id, folder) = try makeWork()
        try model.library.move(id, to: .channel("UCmadeup-kettle"))
        var contents = try Contents.read(folder)
        contents.fps = 60
        contents.scenes[0].length = 90
        contents.scenes[1].length = 90 + Double(extraFrames) / 60
        try contents.write(to: folder)

        let answer = try await handOver(id, folder)
        #expect(answer.contains("YouTube will treat it as a normal video") == (extraFrames == 1))
        #expect(model.library.video(id)?.status == .ready)
    }

    @Test func aBrokenHandOverChangesNothing() async throws {
        let (id, folder) = try makeWork(breaks: 0.5)
        let before = model.library.video(id)
        let problem = await #expect(throws: ToolProblem.self) { try await self.handOver(id, folder) }
        #expect(problem?.message.contains("scene \"Net\", at 0.5, 0.733, 0.967 s: Error: It broke.") == true)
        #expect(before?.status == .notMade)
        #expect(Library(places: places).video(id) == before)
        let versions = try #require(before).folder.appending(path: "versions")
        #expect(try FileManager.default.contentsOfDirectory(atPath: versions.path) == [])
    }

    @Test func aClosedFolderIsRefused() async throws {
        let (id, folder) = try makeWork()
        try await handOver(id, folder)
        let after = model.library.video(id)
        let problem = await #expect(throws: ToolProblem.self) { try await self.handOver(id, folder) }
        #expect(
            problem?.message
                == "This working folder was taken in and is closed. The next change begins with start_change.")
        #expect(model.library.video(id) == after)
    }

    // MARK: Changes

    /// Lengthens the first scene in a working folder.
    private func change(_ folder: URL, length: Double) throws {
        var contents = try Contents.read(folder)
        contents.scenes[0].length = length
        try contents.write(to: folder)
    }

    @Test func theSecondOfTwoAgentsIsRefused() async throws {
        let (id, first) = try makeWork()
        try await handOver(id, first)
        let folders = [try model.library.startWork(id), try model.library.startWork(id)]
        for folder in folders { try change(folder, length: 2) }

        try await handOver(id, folders[0])
        let after = model.library.video(id)
        let problem = await #expect(throws: ToolProblem.self) { try await self.handOver(id, folders[1]) }
        #expect(problem?.message.hasPrefix("Not taken in. The video has changed since this working folder was made") == true)
        #expect(model.library.video(id) == after)
        #expect(try model.library.work(at: folders[1], of: id).closed == false)
        #expect(try Contents.read(folders[1]).scenes[0].length == 2)
    }

    @Test func anAgentThatStartedBeforeTheUserWentBackIsRefused() async throws {
        let (id, first) = try makeWork()
        try await handOver(id, first)
        try await handOver(id, model.library.startWork(id))
        let folder = try model.library.startWork(id)
        try change(folder, length: 2)
        try model.library.goBack(id, to: 1)

        let after = model.library.video(id)
        let problem = await #expect(throws: ToolProblem.self) { try await self.handOver(id, folder) }
        #expect(problem?.message.contains("or the user went back to an older version") == true)
        #expect(after?.current == 3)
        #expect(model.library.video(id) == after)
    }

    @Test func undoStartsAnewAfterAHandOver() async throws {
        let (id, first) = try makeWork()
        try await handOver(id, first)
        let editor = Editor(video: id, model: model)
        model.editor = editor
        let session = try #require(editor.session)
        let folder = try model.library.startWork(id)
        try change(folder, length: 2)
        session.change { $0.captions[0].text = "You press C2." }
        #expect(session.canUndo)
        try await handOver(id, folder)

        #expect(!session.canUndo)
        let merged = try Contents.read(#require(model.library.currentFolder(id)))
        #expect(session.contents == merged)
        #expect(merged.captions[0].text == "You press C2.")
        #expect(merged.scenes[0].length == 2)
    }

    @Test func theVersionBeforeAChangeIsKept() async throws {
        let (id, first) = try makeWork()
        try await handOver(id, first)
        let version = try #require(model.library.currentFolder(id))
        var edited = try Contents.read(version)
        edited.captions[0].text = "You press C2."
        try edited.write(to: version)

        let folder = try model.library.startWork(id)
        try change(folder, length: 2)
        try Data("new".utf8).write(to: folder.appending(path: "blocks.css"))
        let start = Date.now
        try await handOver(id, folder)

        let video = try #require(Library(places: places).video(id))
        #expect(video.current == 2)
        #expect(video.versions.map(\.number) == [1, 2])
        #expect(try #require(video.versions[0].replaced) >= start)
        #expect(video.versions[1].replaced == nil)
        #expect(try Contents.read(version) == edited)
        #expect(FileManager.default.contentsEqual(
            atPath: version.appending(path: "blocks.css").path, andPath: first.appending(path: "blocks.css").path))
    }

    @Test func aValueWhoseControlIsGoneIsDropped() async throws {
        func write(_ words: [String], in folder: URL) throws {
            let controls = words.map { "{ name: '\($0)', type: 'text', value: '' }" }.joined(separator: ", ")
            let page = """
                <!doctype html>\(words.map { "<p id=\"\($0)\"></p>" }.joined())
                <script>
                window.scene = {
                  controls: [\(controls)],
                  set(name, value) { document.getElementById(name).textContent = value }
                }
                </script>
                """
            try Data(page.utf8).write(to: folder.appending(path: "words.html"))
        }
        let (id, first) = try makeWork()
        try write(["headline", "footer"], in: first)
        var contents = try Contents.read(first)
        contents.scenes[1].page = "words.html"
        try contents.write(to: first)
        try await handOver(id, first)
        let version = try #require(model.library.currentFolder(id))
        contents = try Contents.read(version)
        contents.scenes[1].values = ["headline": .text("Net"), "footer": .text("The end")]
        try contents.write(to: version)

        let folder = try model.library.startWork(id)
        try write(["headline"], in: folder)
        try await handOver(id, folder)
        let changed = try Contents.read(#require(model.library.currentFolder(id)))
        #expect(changed.scenes[1].values == ["headline": .text("Net")])
    }

    @Test func aVideoMadeFromAnotherKeepsItsCutAndLogo() async throws {
        let (id, first) = try makeWork()
        try await handOver(id, first)
        let version = try #require(model.library.currentFolder(id))
        var edited = try Contents.read(version)
        edited.scenes[1].cutEnd = 0.25
        edited.top = [Top(id: "t1", type: .picture, file: "/files/logo.png", x: 540, y: 200, width: 300, from: 0, to: 1)]
        try edited.write(to: version)

        let second = try model.library.create(NewVideo(name: "Second", owner: .other, shape: .vertical)).id
        let folder = try model.library.startWork(second, from: id)
        var contents = edited
        contents.scenes[0].length = 2
        contents.scenes[1].cutEnd = 0
        contents.top = []
        try contents.write(to: folder)
        try await handOver(second, folder)

        let made = try Contents.read(#require(model.library.currentFolder(second)))
        #expect(made.scenes.map(\.length) == [2, 1])
        #expect(made.scenes[1].cutEnd == 0.25)
        #expect(made.top == edited.top)
    }
}
