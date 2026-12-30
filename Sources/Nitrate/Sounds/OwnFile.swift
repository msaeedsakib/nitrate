import AVFoundation

/// A file the user wants to add to a video.
enum OwnFile {
    enum Kind {
        case sound, clip, picture
    }

    fileprivate struct Problem: LocalizedError {
        let errorDescription: String?
    }

    /// Throws the reason why macOS cannot play or show it.
    static func check(_ file: URL, as kind: Kind) async throws {
        do {
            if kind == .picture {
                if SmallPicture.read(file) != nil { return }
            } else {
                let asset = AVURLAsset(url: file)
                if try await asset.loadTracks(withMediaType: kind == .sound ? .audio : .video).isEmpty {
                    throw Problem(errorDescription: kind == .sound ? "This file has no sound." : "This clip has no picture.")
                }
                if try await asset.load(.isPlayable) { return }
            }
            throw CocoaError(.fileReadCorruptFile)
        } catch let problem as Problem {
            throw problem
        } catch {
            // AVFoundation has only a number for some damaged files.
            let error = (error as? AVError)?.code == .unknown ? CocoaError(.fileReadCorruptFile) : error
            throw Problem(errorDescription: (error as NSError).localizedFailureReason ?? error.localizedDescription)
        }
    }

    /// In seconds.
    static func length(_ file: URL) async throws -> Double {
        let asset = AVURLAsset(url: file, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        return try await asset.load(.duration).seconds
    }
}

extension Library {
    /// Copies a sound into the video's `files/`, and turns it into M4A before when it is not WAV, M4A or MP3. Gives the copy.
    func addSound(_ file: URL, to id: UUID) async throws -> URL {
        try await OwnFile.check(file, as: .sound)
        if ["wav", "m4a", "mp3"].contains(file.pathExtension.lowercased()) { return try await add(file, to: id) }

        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let sound = folder.appending(path: file.deletingPathExtension().lastPathComponent).appendingPathExtension("m4a")
        guard let export = AVAssetExportSession(asset: AVURLAsset(url: file), presetName: AVAssetExportPresetAppleM4A) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try await export.export(to: sound, as: .m4a)
        return try await add(sound, to: id)
    }

    private func add(_ file: URL, to id: UUID) async throws -> URL {
        let added = await addFiles([file], to: id)
        if let failure = added.failed.first { throw OwnFile.Problem(errorDescription: failure.reason) }
        return added.copies[0]
    }
}
