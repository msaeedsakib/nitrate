import Foundation

/// The folder of a version or an agent's working folder, `versions/<number>/` or `work/<number>/` in a video's folder.
enum VersionFolder {
    /// The links to the video's `files` and `media`. They are relative, so that they still work after the video's folder was
    /// renamed or moved.
    static let links = ["files", "media"].map { (name: $0, place: "../../\($0)") }

    /// Makes the folder with its links.
    static func make(_ folder: URL) throws {
        let disk = FileManager.default
        try disk.createDirectory(at: folder, withIntermediateDirectories: false)
        for (name, place) in links {
            try disk.createSymbolicLink(atPath: folder.appending(path: name).path, withDestinationPath: place)
        }
    }

    /// Clones the folder, which takes no space on the disk. Links stay links.
    static func copy(_ from: URL, to: URL) throws {
        try FileManager.default.copyItem(at: from, to: to)
    }

    /// Where a path in a `video.json` or in a scene leads, or nothing when that is outside the video's folder. One that
    /// starts with `/` begins at the version's folder too.
    static func file(_ path: String, in folder: URL) -> URL? {
        let folder = folder.resolvingSymlinksInPath()
        let video = folder.deletingLastPathComponent().deletingLastPathComponent().pathComponents
        let file = folder.appending(path: path).standardizedFileURL.resolvingSymlinksInPath()
        return file.pathComponents.starts(with: video) ? file : nil
    }
}
