import Foundation

/// The versions in `versions/`. All of them are kept.
extension Library {
    /// Makes the next version from a folder, with these contents, and makes it the current one. It is there as a whole or not
    /// at all.
    func addVersion(
        to id: UUID, from folder: URL, _ contents: Contents, also change: (inout Video) -> Void = { _ in }
    ) throws {
        let video = try existing(id)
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
                change(&$0)
            }
        } catch {
            try? disk.removeItem(at: unfinished)
            try? disk.removeItem(at: version)
            throw error
        }
        takenIn.forEach { $0(id) }
    }

    /// Makes a copy of an older version the current one, with the user's edits in it.
    func goBack(_ id: UUID, to number: Int) throws {
        beforeTakingIn.forEach { $0(id) }
        let folder = try existing(id).versionFolder(number)
        try addVersion(to: id, from: folder, Contents.read(folder))
    }
}

extension Video {
    /// The one that was replaced last comes first.
    var earlierVersions: [VersionInfo] {
        versions.filter { $0.number != current }.reversed()
    }

    func versionFolder(_ number: Int) -> URL {
        folder.appending(path: "versions/\(number)", directoryHint: .isDirectory)
    }
}
