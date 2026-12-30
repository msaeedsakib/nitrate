import AppKit
import ImageIO
import UniformTypeIdentifiers

/// What the list shows of a video that is made: its thumbnail, or a picture from its middle, and its length in seconds. The
/// pictures are kept as small files, and one that is missing is drawn when it is asked for.
@MainActor @Observable
final class Pictures {
    private struct Shown {
        let length: Double
        var picture: NSImage?
    }

    /// Views follow it. What is only looked up on the way goes to `_shown`, since a view may not change what it follows.
    private var shown: [UUID: Shown] = [:]
    /// The videos whose picture has to be drawn. One is drawn after the other.
    @ObservationIgnored private var waiting: [UUID] = []
    @ObservationIgnored private var isDrawing = false
    @ObservationIgnored private let library: Library
    @ObservationIgnored private let folder: URL

    init(places: Places, library: Library) {
        self.library = library
        folder = places.caches.appending(path: "Pictures", directoryHint: .isDirectory)
        library.gone.append { [weak self] id in
            guard let self else { return }
            shown[id] = nil
            try? FileManager.default.removeItem(at: file(of: id))
        }
        library.takenIn.append { [weak self] in self?.refresh($0) }
        library.gotThumbnail.append { [weak self] in self?.refresh($0) }
    }

    func picture(of video: Video) -> NSImage? { look(at: video)?.picture }

    func length(of video: Video) -> Double? { look(at: video)?.length }

    /// Has to be called when the current version was edited. The old picture shows until a new one is drawn, but its file goes
    /// at once, so that it does not come back when the app quits before that.
    func edited(_ id: UUID) {
        try? FileManager.default.removeItem(at: file(of: id))
        guard let length = length(of: id) else { return shown[id] = nil }
        shown[id] = Shown(length: length, picture: shown[id]?.picture)
    }

    /// Draws the picture anew. It is called when another version became the current one, and has to be when an editor closes
    /// that has changed the video.
    func refresh(_ id: UUID) {
        edited(id)
        if shown[id] != nil { draw(id) }
    }

    private func look(at video: Video) -> Shown? {
        guard video.current != nil else { return nil }
        if let known = shown[video.id] { return known }
        guard let length = length(of: video.id) else { return nil }
        let new = Shown(length: length, picture: NSImage(contentsOf: file(of: video.id)))
        _shown[video.id] = new
        if new.picture == nil { draw(video.id) }
        return new
    }

    /// To the millisecond, without the hair that adding up leaves.
    private func length(of id: UUID) -> Double? {
        library.currentFolder(id).flatMap { try? Contents.read($0) }.map { (Times($0).length * 1000).rounded() / 1000 }
    }

    private func file(of id: UUID) -> URL {
        folder.appending(path: "\(id.uuidString).png")
    }

    private func draw(_ id: UUID) {
        if !waiting.contains(id) { waiting.append(id) }
        if isDrawing { return }
        isDrawing = true
        Task {
            while !waiting.isEmpty { await drawNext() }
            isDrawing = false
        }
    }

    /// A video whose middle cannot be drawn keeps the picture it had.
    private func drawNext() async {
        let id = waiting.removeFirst()
        var picture = await SmallPicture.load(library.video(id)?.thumbnail)
        if picture == nil { picture = await middle(of: id) }
        guard let small = picture.flatMap(Self.small), shown[id] != nil, !waiting.contains(id) else { return }
        shown[id]?.picture = NSImage(data: small)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? small.write(to: file(of: id), options: .atomic)
    }

    private func middle(of id: UUID) async -> CGImage? {
        guard let version = library.currentFolder(id), let contents = try? Contents.read(version) else { return nil }
        let stage = Stage(contents: contents, folder: version)
        defer { stage.close() }
        let middle = Frames.count(Times(contents).length, fps: contents.fps) / 2
        return try? await stage.picture(at: Double(middle) / Double(contents.fps))
    }

    /// As large as a row of the list needs it.
    private static func small(_ picture: CGImage) -> Data? {
        let png = NSMutableData()
        guard let file = CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(file, picture, [kCGImageDestinationImageMaxPixelSize: 160] as CFDictionary)
        return CGImageDestinationFinalize(file) ? png as Data : nil
    }
}
