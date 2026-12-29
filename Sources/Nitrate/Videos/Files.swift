import Foundation

/// What became of files that were added to a video.
struct AddedFiles {
    var copies: [URL] = []
    var failed: [(file: URL, reason: String)] = []
}

extension Library {
    /// Copies files into the video's `files/`, one after the other, so that one that fails does not stop the others.
    /// What the app itself puts there is not `listed`.
    func addFiles(_ files: [URL], to id: UUID, listed: Bool = true) async -> AddedFiles {
        var added = AddedFiles()
        for file in files {
            do {
                guard let video = video(id) else { throw Problem.noSuchVideo }
                let copy = try await Self.copy(file, into: video.folder.appending(path: "files"))
                if listed { try update(id) { $0.files.append(copy.lastPathComponent) } }
                added.copies.append(copy)
            } catch {
                added.failed.append((file, error.localizedDescription))
            }
        }
        return added
    }

    /// Takes a file off the video's list. The copy stays, since a version may use it.
    func removeFile(_ name: String, from id: UUID) throws {
        try update(id) { $0.files.removeAll { $0 == name } }
    }

    private struct Folder: LocalizedError {
        let errorDescription: String? = "It’s a folder, not a file."
    }

    /// Away from the main thread, since footage from another disk takes its time.
    @concurrent
    private nonisolated static func copy(_ file: URL, into folder: URL) async throws -> URL {
        let disk = FileManager.default
        let original = try URL(resolvingAliasFileAt: file, options: [.withoutUI, .withoutMounting])
        if try original.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true { throw Folder() }

        let ending = file.pathExtension.isEmpty ? "" : ".\(file.pathExtension)"
        let name = file.deletingPathExtension().lastPathComponent
        var copy = folder.appending(path: file.lastPathComponent)
        var number = 2
        while true {
            do {
                try disk.copyItem(at: original, to: copy)
                break
            } catch CocoaError.fileWriteFileExists {
                copy = folder.appending(path: "\(name) \(number)\(ending)")
                number += 1
            }
        }
        // A locked original gives a locked copy, whose permissions cannot be set.
        try disk.setAttributes([.immutable: false], ofItemAtPath: copy.path)
        try disk.setAttributes([.posixPermissions: 0o444], ofItemAtPath: copy.path)
        return copy
    }
}
