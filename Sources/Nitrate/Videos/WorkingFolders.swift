import Foundation

/// The folders in `work/`, where agents make versions. They are never cleaned up.
extension Library {
    /// Makes a working folder with the current version in it, or only with the links when there is none. From another video
    /// it gets that one's current version in the size of this video, and the video gets the other one's files and media.
    func startWork(_ id: UUID, from other: UUID? = nil) throws -> URL {
        let video = try existing(id)
        let other = try other.map(existing)
        let disk = FileManager.default
        var number = (video.work.map(\.number).max() ?? 0) + 1
        while disk.fileExists(atPath: video.workingFolder(number).path) { number += 1 }
        let folder = video.workingFolder(number)

        var work = WorkInfo(number: number, base: other == nil ? video.current : nil)
        do {
            if let version = currentFolder(other?.id ?? id) {
                try VersionFolder.copy(version, to: folder)
                var contents = try Contents.read(folder)
                if other != nil {
                    (contents.width, contents.height) = (video.shape.width, video.shape.height)
                    try contents.write(to: folder)
                }
                work.start = contents
            } else {
                try VersionFolder.make(folder)
            }
            if let other {
                for name in ["files", "media"] {
                    let (from, to) = (other.folder.appending(path: name), video.folder.appending(path: name))
                    for file in try disk.contentsOfDirectory(atPath: from.path) {
                        try disk.copyItem(at: from.appending(path: file), to: to.appending(path: file))
                    }
                }
            }
            try update(id) {
                $0.files += other?.files ?? []
                $0.work.append(work)
            }
        } catch {
            try? disk.removeItem(at: folder)
            throw error
        }
        return folder
    }

    /// Makes the next version from a working folder that was checked, with these contents, and closes the folder. The version
    /// is there as a whole or not at all.
    func takeIn(_ id: UUID, folder: URL, contents: Contents) throws {
        let video = try existing(id)
        let work = try work(at: folder, of: id)
        let disk = FileManager.default
        var number = (video.versions.map(\.number).max() ?? 0) + 1
        while disk.fileExists(atPath: video.versionFolder(number).path) { number += 1 }
        let version = video.versionFolder(number)
        // Its links lead to the same place from here.
        let unfinished = version.deletingLastPathComponent().appending(path: ".unfinished", directoryHint: .isDirectory)
        try? disk.removeItem(at: unfinished)

        var contents = contents
        contents.giveIDs()
        do {
            try VersionFolder.copy(folder, to: unfinished)
            try contents.write(to: unfinished)
            try disk.moveItem(at: unfinished, to: version)
            try update(id) {
                for index in $0.versions.indices where $0.versions[index].number == $0.current {
                    $0.versions[index].replaced = .now
                }
                $0.versions.append(VersionInfo(number: number))
                $0.current = number
                if $0.status == .notMade { $0.status = .ready }
                for index in $0.work.indices where $0.work[index].number == work.number { $0.work[index].closed = true }
            }
        } catch {
            try? disk.removeItem(at: unfinished)
            try? disk.removeItem(at: version)
            throw error
        }
        takenIn.forEach { $0(id) }
    }

    /// What is known of a working folder. Any other folder is refused.
    func work(at folder: URL, of id: UUID) throws -> WorkInfo {
        let video = try existing(id)
        let path = folder.resolvingSymlinksInPath().path
        guard let work = video.work.first(where: { video.workingFolder($0.number).resolvingSymlinksInPath().path == path })
        else {
            throw ToolProblem(
                message: "\(folder.path) is not a working folder of this video. Its working folders are in "
                    + "\(video.folder.appending(path: "work").path).")
        }
        return work
    }
}

extension Video {
    func versionFolder(_ number: Int) -> URL {
        folder.appending(path: "versions/\(number)", directoryHint: .isDirectory)
    }

    fileprivate func workingFolder(_ number: Int) -> URL {
        folder.appending(path: "work/\(number)", directoryHint: .isDirectory)
    }
}
