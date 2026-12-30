import AVFoundation
import AppKit
import UniformTypeIdentifiers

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
                if SmallPicture.read(file) != nil || drawing(file) != nil { return }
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

    /// An SVG file, which ImageIO does not read.
    private static func drawing(_ file: URL) -> NSImage? {
        file.pathExtension.lowercased() == "svg" ? NSImage(contentsOf: file) : nil
    }

    fileprivate static func writeM4A(of file: URL, to sound: URL) async throws {
        guard let export = AVAssetExportSession(asset: AVURLAsset(url: file), presetName: AVAssetExportPresetAppleM4A) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try await export.export(to: sound, as: .m4a)
    }

    /// Writes any picture macOS can show as PNG, a drawing with at least 2,160 pixels on its longer side.
    @concurrent
    fileprivate static func writePNG(of file: URL, to png: URL) async throws {
        var picture: CGImage?
        if let drawing = drawing(file) {
            let scale = 2160 / max(drawing.size.width, drawing.size.height)
            var place = CGRect(origin: .zero, size: drawing.size).applying(CGAffineTransform(scaleX: scale, y: scale))
            picture = drawing.cgImage(forProposedRect: &place, context: nil, hints: nil)
        } else if let source = CGImageSourceCreateWithURL(file as CFURL, nil) {
            let upright = [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            ]
            picture = CGImageSourceCreateThumbnailAtIndex(source, CGImageSourceGetPrimaryImageIndex(source), upright as CFDictionary)
        }
        guard let picture, let new = CGImageDestinationCreateWithURL(png as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw CocoaError(.fileReadCorruptFile) }
        CGImageDestinationAddImage(new, picture, nil)
        if !CGImageDestinationFinalize(new) { throw CocoaError(.fileWriteUnknown) }
    }

    /// In seconds.
    static func length(_ file: URL) async throws -> Double {
        let asset = AVURLAsset(url: file, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        return try await asset.load(.duration).seconds
    }
}

extension Library {
    /// Copies a file the user wants to see or hear in the video into its `files/`. Gives the copy.
    func add(_ file: URL, as kind: OwnFile.Kind, to id: UUID) async throws -> URL {
        switch kind {
        case .sound: return try await addSound(file, to: id)
        case .picture: return try await addPicture(file, to: id)
        case .clip:
            try await OwnFile.check(file, as: .clip)
            return try await add(file, to: id)
        }
    }

    /// Copies a picture into the video's `files/`, and turns it into PNG before when a page could not show it.
    private func addPicture(_ file: URL, to id: UUID) async throws -> URL {
        try await OwnFile.check(file, as: .picture)
        let shown = ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "tif", "tiff", "bmp", "pdf"]
        if shown.contains(file.pathExtension.lowercased()) { return try await add(file, to: id) }
        return try await add(file, to: id, turnedInto: "png", by: OwnFile.writePNG)
    }

    /// Copies the file of a font family into the video's `files/`, unless one is there already.
    func addFont(_ family: String, to id: UUID) async throws {
        guard let folder = currentFolder(id) else { throw Problem.noSuchVideo }
        if family == Fonts.system || Fonts.file(for: family, in: folder) != nil { return }
        guard let file = Fonts.installed(family) else { throw CocoaError(.fileNoSuchFile) }
        _ = try await add(file, to: id, listed: false)
    }

    /// Copies a sound into the video's `files/`, and turns it into M4A before when it is not WAV, M4A or MP3. Gives the copy.
    func addSound(_ file: URL, to id: UUID) async throws -> URL {
        try await OwnFile.check(file, as: .sound)
        if ["wav", "m4a", "mp3"].contains(file.pathExtension.lowercased()) { return try await add(file, to: id) }
        return try await add(file, to: id, turnedInto: "m4a", by: OwnFile.writeM4A)
    }

    private func add(
        _ file: URL, to id: UUID, turnedInto ending: String, by write: (_ file: URL, _ new: URL) async throws -> Void
    ) async throws -> URL {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let new = folder.appending(path: file.deletingPathExtension().lastPathComponent).appendingPathExtension(ending)
        try await write(file, new)
        return try await add(new, to: id)
    }

    private func add(_ file: URL, to id: UUID, listed: Bool = true) async throws -> URL {
        let added = await addFiles([file], to: id, listed: listed)
        if let failure = added.failed.first { throw OwnFile.Problem(errorDescription: failure.reason) }
        return added.copies[0]
    }
}
