import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The picture YouTube shows for a video. It is a file in the video's `files/` or `media/`, since an upload takes only those
/// two folders and the current version with it.
enum Thumbnail {
    /// YouTube takes no file as large as this.
    static let limit = 50_000_000

    /// Draws a moment of the current version, in seconds, and keeps it as a picture. Gives its path in the video's folder.
    @MainActor
    static func moment(_ t: Double, of video: Video) async throws -> String {
        guard let current = video.current else {
            throw ToolProblem(message: "The video is Not made yet, so it has no moments.")
        }
        let version = video.versionFolder(current)
        let contents = try Contents.read(version)
        let time = try Look.frame(at: t, of: contents, called: "the video")
        let stage = Stage(contents: contents, folder: version)
        defer { stage.close() }
        let picture = try await stage.picture(at: time).file(as: .png)
        try Task.checkCancellation()
        let file = try video.folder.appending(path: "files/Thumbnail.png").withFreeName {
            try picture.write(to: $0, options: .withoutOverwriting)
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: file.path)
        return "files/\(file.lastPathComponent)"
    }

    /// The path of a picture in the video's folder. One that is not in `files/` or `media/` is copied into `files/`.
    @concurrent
    static func take(_ file: URL, for video: Video) async throws -> String {
        guard SmallPicture.read(file) != nil else { throw Styles.Problem.notAPicture }
        let place = file.resolvingSymlinksInPath().path
        let folder = video.folder.resolvingSymlinksInPath().path + "/"
        if ["files/", "media/"].contains(where: { place.hasPrefix(folder + $0) }) {
            return String(place.dropFirst(folder.count))
        }
        let copy = try await Library.copy(file, into: video.folder.appending(path: "files"))
        return "files/\(copy.lastPathComponent)"
    }

    /// `ready` away from the main thread.
    @concurrent
    static func load(_ file: URL) async throws -> (Data, String) { try ready(file) }

    /// The bytes for YouTube and their type. What is not a JPEG or PNG below the limit becomes a JPEG that is.
    static func ready(_ file: URL) throws -> (Data, String) {
        let data = try Data(contentsOf: file)
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { throw Styles.Problem.notAPicture }
        let type = CGImageSourceGetType(source).flatMap { UTType($0 as String) }
        if let type, [.jpeg, .png].contains(type), data.count < limit, let name = type.preferredMIMEType {
            return (data, name)
        }
        // A picture of this size stays far below the limit.
        guard let picture = SmallPicture.read(source, longest: 3840) else { throw Styles.Problem.notAPicture }
        return (try picture.file(as: .jpeg), "image/jpeg")
    }
}

extension Video {
    /// The one that is set, or that of the newest post. It counts only on a channel.
    var thumbnail: URL? {
        owner == .other ? nil : (form.thumbnail ?? posts.last?.values.thumbnail).map { folder.appending(path: $0) }
    }
}
