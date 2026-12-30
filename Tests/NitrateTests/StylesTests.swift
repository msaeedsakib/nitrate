import Foundation
import Testing

@testable import Nitrate

@MainActor
final class StylesTests {
    private let home = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    private lazy var places = Places(home: home)
    private lazy var library = Library(places: places)
    private lazy var channels = Channels(places: places, youtube: YouTube(places: places))
    private lazy var styles = Styles(places: places, library: library, channels: channels)

    deinit {
        try? FileManager.default.removeItem(at: home)
    }

    @Test func aRemovedFirstStyleStaysAway() throws {
        let museum = try #require(styles.list.first { $0.name == "Museum" })
        try styles.remove(museum.id)

        let again = Styles(places: places, library: library, channels: channels).list
        #expect(again == styles.list)
        #expect(again.count == 15)
        #expect(!again.contains { $0.name == "Museum" })
    }

    @Test(arguments: ["Museum", "mUSEUM "])
    func aNameThatIsInTheListIsRefused(name: String) throws {
        let before = styles.list
        #expect(throws: Styles.Problem.taken) { try styles.add(name: name, line: "Another museum.") }
        #expect(throws: Styles.Problem.taken) {
            try styles.change(before[0].id, name: name, line: "Another museum.", picture: nil)
        }
        #expect(styles.list == before)
    }

    @Test func aVideoFollowsItsStyleAndKeepsItWhenItIsRemoved() throws {
        let style = try styles.add(name: "Paper collage", line: "Cut paper.")
        let video = try library.create(
            NewVideo(name: "Vending machine", owner: .other, shape: .vertical, style: styles.choice(for: "paper COLLAGE")))
        func shown() throws -> Style { styles.resolve(try #require(library.video(video.id)?.style)) }

        let picture = home.appending(path: "Example.png")
        try #require(Data(base64Encoded: Self.pixel)).write(to: picture)
        try styles.change(style.id, name: "Collage", line: "Torn paper.", picture: picture)
        let changed = try shown()
        #expect(changed.name == "Collage")
        #expect(changed.line == "Torn paper.")

        try styles.remove(style.id)
        #expect(!styles.list.contains { $0.id == style.id })
        library = Library(places: places)
        #expect(try shown() == changed)
        let kept = try #require(styles.picture(try shown()))
        #expect(try Data(contentsOf: kept) == Data(contentsOf: picture))
    }

    private static let pixel =
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="
}
