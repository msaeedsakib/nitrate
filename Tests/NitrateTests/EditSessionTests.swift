import Foundation
import Testing

@testable import Nitrate

@MainActor
final class EditSessionTests {
    private let home = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    private lazy var model = AppModel(places: Places(home: home))

    deinit {
        try? FileManager.default.removeItem(at: home)
    }

    /// Opens a new video with one scene, which is 1 second long, in the editor.
    private func open() throws -> (id: UUID, session: EditSession) {
        let library = model.library
        let video = try library.create(NewVideo(name: "Vending machine", owner: .other, shape: .vertical))
        try VersionFolder.make(video.versionFolder(1))
        try Contents(width: 1080, height: 1920, fps: 30, scenes: [SceneItem(id: "s1", name: "Net", page: "net.html", length: 1)])
            .write(to: video.versionFolder(1))
        try library.update(video.id) { ($0.current, $0.versions, $0.status) = (1, [VersionInfo(number: 1)], .ready) }
        let editor = Editor(video: video.id, model: model)
        model.editor = editor
        return (video.id, try #require(editor.session))
    }

    private func length(in version: Int, of id: UUID) throws -> Double {
        try Contents.read(#require(model.library.video(id)).versionFolder(version)).scenes[0].length
    }

    @Test func editsAreUndoneAndRedoneOneByOne() throws {
        let (_, session) = try open()
        var steps = [session.contents]
        for length in [2.0, 3, 4] {
            session.change { $0.scenes[0].length = length }
            steps.append(session.contents)
        }
        for step in steps.dropLast().reversed() {
            session.undo()
            #expect(session.contents == step)
        }
        #expect(!session.canUndo)
        for step in steps.dropFirst() {
            session.redo()
            #expect(session.contents == step)
        }
        #expect(!session.canRedo)

        session.undo()
        session.change { $0.scenes[0].length = 5 }
        #expect(!session.canRedo)
        session.undo()
        #expect(session.contents == steps[2])
    }

    @Test func aCaptionWithoutWordsIsRemovedAndComesBackWithThem() throws {
        let (_, session) = try open()
        session.add { $0.addCaption("You pick your chips.", at: 0) }
        let caption = try #require(session.selection)
        let before = session.contents
        for words in ["You pick", "Y", ""] { session.type(words, into: caption) }
        #expect(session.contents.captions.map(\.text) == [""])
        session.endWords()
        #expect(session.contents.captions.isEmpty)
        session.undo()
        #expect(session.contents == before)
    }

    @Test func wordsThatWereEmptiedAreGoneBeforeTheNextCaptionComes() throws {
        let (_, session) = try open()
        session.add { $0.addCaption("You pick your chips.", at: 0) }
        let before = session.contents
        session.type("", into: try #require(session.selection))
        session.add { $0.addCaption("Now", at: 0) }
        #expect(session.contents.captions.map(\.text) == ["Now"])
        session.undo()
        #expect(session.contents.captions.isEmpty)
        session.undo()
        #expect(session.contents == before)
    }

    @Test func theSameFieldOfTwoThingsIsTwoSteps() throws {
        let (_, session) = try open()
        session.add { $0.addCaption("You pick your chips.", at: 0) }
        session.add { $0.addCaption("Now", at: 0) }
        var steps = [session.contents]
        for index in 0...1 {
            session.selection = .caption(session.contents.captions[index].id)
            session.change(group: "To") { $0.captions[index].to = 1.5 }
            steps.append(session.contents)
        }
        session.undo()
        #expect(session.contents == steps[1])
        session.undo()
        #expect(session.contents == steps[0])
    }

    /// While 1500 is typed the width is 1, 15 and 150 first, and a picture that small has to be further inside.
    @Test func aWidthThatIsTypedLeavesThePictureWhereItIs() throws {
        let (_, session) = try open()
        session.change {
            $0.top = [Top(id: "logo", type: .picture, file: "logo.png", x: -500, y: 960, width: 1600, from: 0, to: 1)]
        }
        for width in [1.0, 15, 150, 1500] {
            session.change(group: "Width") {
                $0.changeTop("logo", least: CGSize(width: 1, height: 1)) { $0.measure = width }
            }
        }
        #expect(session.contents.top[0].width == 1500)
        #expect(session.contents.top[0].x == -500)
    }

    @Test func anEditIsOnDiskWithinTwoSecondsWhileOthersFollow() async throws {
        let (id, session) = try open()
        let limit = ContinuousClock.now + .seconds(2)
        session.change { $0.scenes[0].length = 2 }
        var next = 3.0
        while try length(in: 1, of: id) < 2, ContinuousClock.now < limit {
            session.change { $0.scenes[0].length = next }
            next += 1
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(ContinuousClock.now < limit)
        #expect(try length(in: 1, of: id) >= 2)
    }

    @Test func goingBackKeepsBothOlderVersions() throws {
        let (id, session) = try open()
        session.change { $0.scenes[0].length = 2 }
        try model.library.goBack(id, to: 1)
        session.change { $0.scenes[0].length = 3 }
        let start = Date.now
        try model.library.goBack(id, to: 1)
        #expect(session.contents.scenes[0].length == 2)
        #expect(!session.canUndo)
        session.change { $0.scenes[0].length = 4 }
        try session.write()

        let video = try #require(model.library.video(id))
        #expect(video.current == 3)
        #expect(video.status == .ready)
        #expect(video.earlierVersions.map(\.number) == [2, 1])
        #expect(try #require(video.earlierVersions[0].replaced) >= start)
        #expect(try #require(video.earlierVersions[1].replaced) <= start)
        #expect(try (1...3).map { try length(in: $0, of: id) } == [2, 3, 4])
    }
}
