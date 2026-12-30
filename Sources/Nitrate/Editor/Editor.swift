import Foundation

/// The video that is open in the editor.
@MainActor @Observable
final class Editor {
    let video: UUID
    private(set) var preview: Preview?
    /// That of the version before, which shows until the new one has drawn its first picture.
    private(set) var leaving: Preview?
    /// Whether the first version has drawn its first picture.
    private(set) var isReady = false
    /// Why the video could not be opened.
    private(set) var problem: String?
    var selection: Selection?
    /// How many times longer than its place the timeline is.
    private(set) var zoom = 1.0
    /// The timeline sets it, since it depends on its width.
    var largestZoom = 1.0

    init(video: UUID) {
        self.video = video
    }

    /// Shows a version. When there was one before, the new one shows at the same time.
    func open(_ folder: URL) async {
        do {
            var contents = try Contents.read(folder)
            contents.giveIDs()
            let new = Preview(folder: folder, contents: contents)
            if let old = preview {
                old.pause()
                new.resolution = old.resolution
                new.jump(to: old.time)
                leaving?.close()
                leaving = old
            }
            preview = new
            problem = nil
            if let selected = selection, !contents.has(selected) { selection = nil }
            await new.ready()
            isReady = true
        } catch {
            problem = error.localizedDescription
            preview?.close()
            preview = nil
        }
        leaving?.close()
        leaving = nil
    }

    func zoom(to new: Double) {
        zoom = min(max(1, new), largestZoom)
    }

    func zoomIn() { zoom(to: zoom * 1.5) }
    func zoomOut() { zoom(to: zoom / 1.5) }

    func close() {
        preview?.close()
        leaving?.close()
        (preview, leaving) = (nil, nil)
    }
}

extension Contents {
    fileprivate func has(_ thing: Selection) -> Bool {
        switch thing {
        case .scene(let id): scenes.contains { $0.id == id }
        case .sound(let id): sounds.contains { $0.id == id }
        case .caption(let id): captions.contains { $0.id == id }
        case .top(let id): top.contains { $0.id == id }
        }
    }
}
