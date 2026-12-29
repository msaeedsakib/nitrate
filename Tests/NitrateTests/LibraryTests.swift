import Foundation
import Testing

@testable import Nitrate

@MainActor
final class LibraryTests {
    private let home = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    private lazy var places = Places(home: home)
    private var root: URL { places.videos }
    private lazy var library = Library(places: places)

    deinit {
        try? FileManager.default.removeItem(at: home)
    }

    private func create(_ name: String) throws -> Video {
        try library.create(NewVideo(name: name, owner: .other, shape: .vertical))
    }

    private func wait(until condition: () -> Bool) async throws {
        for _ in 0..<100 where !condition() { try await Task.sleep(for: .milliseconds(50)) }
        try #require(condition())
    }

    @Test func aTakenFolderNameGetsANumber() throws {
        #expect(try create("Vending machine").folder.lastPathComponent == "Vending machine")
        #expect(try create("Vending machine").folder.lastPathComponent == "Vending machine 2")
        #expect(library.videos.map(\.name) == ["Vending machine", "Vending machine"])
    }

    @Test func charactersAFolderCannotHaveBecomeHyphens() throws {
        let video = try create(".Chips/Coins: 1.5")
        #expect(video.folder.lastPathComponent == "-Chips-Coins- 1.5")
        #expect(video.name == ".Chips/Coins: 1.5")
    }

    @Test func aRenamedVideoKeepsItsFolder() throws {
        let video = try create("Vending machine")
        try library.update(video.id) { $0.name = "Snacks" }

        let again = try #require(Library(places: places).video(video.id))
        #expect(again.name == "Snacks")
        #expect(again.folder == video.folder)
        #expect(again == library.video(video.id))
    }

    @Test func foldersThatComeAndGoAreFollowed() async throws {
        let video = try create("Vending machine")
        let elsewhere = home.appending(path: "Elsewhere")

        try FileManager.default.moveItem(at: video.folder, to: elsewhere)
        try await wait { library.videos.isEmpty }

        try FileManager.default.moveItem(at: elsewhere, to: video.folder)
        try await wait { library.videos == [video] }
    }

    @Test func aRenamedFolderIsTheSameVideo() async throws {
        let video = try create("Vending machine")
        try FileManager.default.moveItem(at: video.folder, to: root.appending(path: "Snacks"))
        try await wait { library.videos.first?.folder.lastPathComponent == "Snacks" }
        #expect(library.videos.map(\.id) == [video.id])
    }

    @Test(arguments: [true, false])
    func aCopiedFolderBecomesAVideoOfItsOwn(whileOpen: Bool) async throws {
        let video = try create("Vending machine")
        let copy = root.appending(path: "Vending machine copy", directoryHint: .isDirectory)
        let created = try FileManager.default.attributesOfItem(atPath: video.folder.path)[.creationDate]
        try FileManager.default.copyItem(at: video.folder, to: copy)
        try FileManager.default.setAttributes([.creationDate: created as Any], ofItemAtPath: copy.path)

        if !whileOpen { library = Library(places: places) }
        try await wait { library.videos.count == 2 }
        #expect(library.video(video.id)?.folder == video.folder)
        #expect(Set(library.videos.map(\.id)).count == 2)
        #expect(Set(Library(places: places).videos) == Set(library.videos))
    }

    @Test func aFolderMovedOutIsGoneAndARenamedOneIsNot() async throws {
        let video = try create("Vending machine")
        var gone: [UUID] = []
        library.gone.append { gone.append($0) }

        let renamed = root.appending(path: "Snacks", directoryHint: .isDirectory)
        try FileManager.default.moveItem(at: video.folder, to: renamed)
        try await wait { library.video(video.id)?.folder == renamed }
        #expect(gone.isEmpty)

        try FileManager.default.moveItem(at: renamed, to: home.appending(path: "Elsewhere"))
        try await wait { library.videos.isEmpty }
        #expect(gone == [video.id])
    }

    @Test func aFolderThatCannotBeReadIsDamagedAndCanBeDeleted() async throws {
        let video = try create("Vending machine")
        try Data("{".utf8).write(to: video.folder.appending(path: "nitrate.json"))
        try await wait { library.damaged == [video.folder] }
        #expect(library.videos.isEmpty)

        try library.delete(folder: video.folder)
        #expect(library.damaged.isEmpty)
        let trash = try #require(places.trash)
        #expect(FileManager.default.fileExists(atPath: trash.appending(path: "Vending machine/nitrate.json").path))
    }
}
