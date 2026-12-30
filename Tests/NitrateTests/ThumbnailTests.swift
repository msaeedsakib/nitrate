import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import Nitrate

@MainActor
final class ThumbnailTests {
    private let home = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    private lazy var library = Library(places: Places(home: home))

    init() throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: home)
    }

    private func picture(_ type: UTType) throws -> Data {
        let context = CGContext(
            data: nil, width: 160, height: 90, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.5, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 160, height: 90))
        return try context.makeImage()!.file(as: type)
    }

    private func type(of data: Data) throws -> String? {
        CGImageSourceGetType(try #require(CGImageSourceCreateWithData(data as CFData, nil))) as String?
    }

    @Test func aPictureOfAnotherTypeIsConverted() throws {
        let file = home.appending(path: "Kettle.tiff")
        try picture(.tiff).write(to: file)
        let (data, type) = try Thumbnail.ready(file)
        #expect(type == "image/jpeg")
        #expect(try self.type(of: data) == UTType.jpeg.identifier)
    }

    @Test func onlyAPictureThatIsTooLargeIsMadeSmaller() throws {
        let file = home.appending(path: "Kettle.png")
        // What comes after the end of a PNG does not count as a part of its picture.
        var large = try picture(.png)
        large.append(Data(count: 49_999_999 - large.count))
        try large.write(to: file)
        #expect(try Thumbnail.ready(file) == (large, "image/png"))

        large.append(0)
        try large.write(to: file)
        let (data, type) = try Thumbnail.ready(file)
        #expect(data.count < 50_000_000)
        #expect(try self.type(of: data) == UTType(mimeType: type)?.identifier)
    }

    /// An agent reaches the video's files through its working folder.
    @Test func aMomentThatIsKeptCannotBeWrittenOver() async throws {
        let id = try library.create(
            NewVideo(name: "Steam", owner: .channel("UCmadeup-kettle"), kind: .short, shape: .vertical)
        ).id
        let version = try #require(library.video(id)).versionFolder(1)
        try VersionFolder.make(version)
        try Data("<!doctype html><script>window.scene = {}</script>".utf8).write(to: version.appending(path: "steam.html"))
        let scene = SceneItem(id: "s1", name: "Steam", page: "steam.html", length: 1)
        try Contents(width: 1080, height: 1920, fps: 30, scenes: [scene]).write(to: version)
        try library.update(id) { ($0.current, $0.versions) = (1, [VersionInfo(number: 1)]) }

        let video = try #require(library.video(id))
        let file = video.folder.appending(path: try await Thumbnail.moment(0, of: video))
        #expect(!FileManager.default.isWritableFile(atPath: file.path))
    }

    @Test func aPictureFromAWorkingFolderIsCopied() async throws {
        let kettle = Owner.channel("UCmadeup-kettle")
        let video = try library.create(NewVideo(name: "Steam", owner: kettle, kind: .short, shape: .vertical))
        let file = video.folder.appending(path: "work/1/Kettle.png")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try picture(.png).write(to: file)

        let path = try await Thumbnail.take(file, for: video)
        try library.setForm(video.id) { $0.thumbnail = path }
        try FileManager.default.removeItem(at: file)
        #expect(library.video(video.id)?.form.thumbnail == "files/Kettle.png")
        let copy = try #require(library.video(video.id)?.thumbnail)
        #expect(try Data(contentsOf: copy) == picture(.png))
        #expect(try await Thumbnail.take(copy, for: video) == path)
    }
}
