import Foundation
import MCP
import Testing

@testable import Nitrate

@MainActor
final class WorkingFolderTests {
    private let home = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    private lazy var places = Places(home: home)
    private lazy var model = AppModel(places: places)
    private var library: Library { model.library }

    deinit {
        try? FileManager.default.removeItem(at: home)
    }

    /// A video whose version 1 has one scene, cut by the user, and a page for it.
    private func makeVideo() throws -> Video {
        let style = try #require(model.styles.list.first)
        let id = try library.create(
            NewVideo(
                name: "Vending machine", owner: .other, shape: .vertical, request: "How it knows your chips fell",
                style: .listed(style.id, last: style))
        ).id
        try library.update(id) { $0.current = 1 }
        let version = try #require(library.currentFolder(id))
        try VersionFolder.make(version)
        try Data("the page".utf8).write(to: version.appending(path: "net.html"))
        try Contents(
            width: 1080, height: 1920, fps: 30,
            scenes: [SceneItem(id: "s1", name: "Net", page: "net.html", length: 6, cutEnd: 1)]
        ).write(to: version)
        return try library.existing(id)
    }

    private func text(_ path: String, in folder: URL) throws -> String {
        try String(contentsOf: folder.appending(path: path), encoding: .utf8)
    }

    @Test func aWorkingFolderAndItsVersionGoTheirOwnWays() throws {
        let video = try makeVideo()
        let version = try #require(library.currentFolder(video.id))
        let start = try Contents.read(version)
        let folder = try library.startWork(video.id)

        try Data("changed".utf8).write(to: folder.appending(path: "net.html"))
        #expect(try text("net.html", in: version) == "the page")
        for name in ["files", "media"] {
            #expect(
                folder.appending(path: name).resolvingSymlinksInPath()
                    == video.folder.appending(path: name).resolvingSymlinksInPath())
        }

        var edited = start
        edited.scenes[0].cutEnd = 2
        try edited.write(to: version)
        let again = Library(places: places)
        #expect(try again.work(at: folder, of: video.id) == WorkInfo(number: 1, base: 1, start: start))
        #expect(try Contents.read(folder) == start)
    }

    @Test func aVideoMadeFromAnotherHasACopyOfWhatItHolds() async throws {
        let first = try makeVideo()
        for (path, listed) in [("files/logo.png", true), ("files/font.ttf", false), ("media/music.wav", false)] {
            try Data(path.utf8).write(to: first.folder.appending(path: path))
            if listed { try library.update(first.id) { $0.files = ["logo.png"] } }
        }
        let disk = FileManager.default
        let before = try disk.subpathsOfDirectory(atPath: first.folder.path).sorted()
        let info = try text("nitrate.json", in: first.folder)

        let tool = try #require(AgentTools.all(model).first { $0.name == "create_video" })
        _ = try await tool.run(
            Arguments(values: [
                "name": "Wide", "for": "Other", "shape": "horizontal", "from": .string(first.id.uuidString),
            ]), ToolProgress())

        let second = try #require(library.videos.first { $0.name == "Wide" })
        #expect(second.request == first.request)
        #expect(second.style == first.style)
        #expect(second.files == ["logo.png"])
        #expect(second.status == .notMade)
        for path in ["files/logo.png", "files/font.ttf", "media/music.wav"] {
            #expect(try text(path, in: second.folder) == path)
        }
        let folder = second.folder.appending(path: "work/1")
        var contents = try Contents.read(#require(library.currentFolder(first.id)))
        (contents.width, contents.height) = (1920, 1080)
        #expect(try Contents.read(folder) == contents)
        #expect(second.work == [WorkInfo(number: 1, start: contents)])
        #expect(try text("net.html", in: folder) == "the page")

        #expect(try disk.subpathsOfDirectory(atPath: first.folder.path).sorted() == before)
        #expect(try text("nitrate.json", in: first.folder) == info)
        #expect(try Contents.read(#require(library.currentFolder(first.id))).width == 1080)
    }
}
