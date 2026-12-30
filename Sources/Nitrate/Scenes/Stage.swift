import CoreGraphics
import Foundation

/// A page that could not be drawn.
struct SceneFailure: LocalizedError, Hashable {
    /// The name of the scene, or `Stage.captionsPage` or `Stage.ownPage`.
    let scene: String
    /// The time the page was given: from the start of the uncut scene, or of the video for the other two pages.
    let moment: Double
    /// The page's own words.
    let message: String

    var errorDescription: String? {
        switch scene {
        case Stage.captionsPage: "Couldn’t show the captions. \(message)"
        case Stage.ownPage: "Couldn’t show the clips, pictures and text on top. \(message)"
        default: "The scene “\(scene)” stopped working. \(message)"
        }
    }
}

/// Something that went wrong in a page, also when it could be drawn all the same.
struct SceneNote: Hashable {
    /// As in `SceneFailure`.
    let scene: String
    let message: String
}

/// Draws the whole picture of a video at any moment: its scenes, the things on top and the captions. The folder is that of
/// a version. It draws one moment at a time, and has to be closed when it is not needed any more.
@MainActor
final class Stage {
    nonisolated static let captionsPage = "captions page"
    nonisolated static let ownPage = "clips, pictures and texts on top"

    private enum Key: Hashable {
        case scene(String), own, captions
    }

    private struct Layer {
        let key: Key
        let name: String
        let page: String
        /// The time in the page itself.
        let time: Double
        /// What the page gets right after it was opened.
        let fill: (ScenePage) async throws -> Void
    }

    /// Of the pages that are closed again. Complete after `close`.
    private(set) var notes: [SceneNote] = []

    private let contents: Contents
    private let folder: URL
    private let times: Times
    private var open: [Key: (name: String, page: ScenePage, window: OffscreenWindow)] = [:]

    init(contents: Contents, folder: URL) {
        var contents = contents
        contents.giveIDs()
        self.contents = contents
        self.folder = folder
        times = Times(contents)
    }

    func picture(at t: Double) async throws -> CGImage {
        let context = CGContext(
            data: nil, width: contents.width, height: contents.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        try await draw(at: t, into: context)
        return context.makeImage()!
    }

    /// Fills the context from its origin on, one pixel of the video on one unit.
    func draw(at t: Double, into context: CGContext) async throws {
        let layers = layers(at: t)
        for case .scene(let id) in open.keys where !layers.contains(where: { $0.key == .scene(id) }) {
            close(.scene(id))
        }
        let area = CGRect(x: 0, y: 0, width: contents.width, height: contents.height)
        context.setFillColor(.black)
        context.fill(area)
        for layer in layers { context.draw(try await picture(of: layer), in: area) }
    }

    func close() {
        for key in open.keys { close(key) }
    }

    /// From the bottom up.
    private func layers(at t: Double) -> [Layer] {
        var layers = times.scenes(at: t).compactMap { placed in
            contents.scenes.first { $0.id == placed.id }.map { layer(of: $0, at: max(0, t - placed.start) + placed.skip) }
        }
        let ownCaptions = contents.captionsPage == nil ? times.captions : []
        if (times.top + ownCaptions).contains(where: { $0.plays(at: t) }) {
            layers.append(
                Layer(key: .own, name: Self.ownPage, page: Resources.ownPage, time: t) { [contents, times, folder] page in
                    let fonts = ShownThing.FontFile.all(in: contents, folder: folder)
                    try await page.setThings(ShownThing.all(in: contents, times, fonts: fonts))
                    if contents.captionsPage == nil { try await page.setCaptions(ShownCaption.all(in: contents, times)) }
                })
        }
        if let page = contents.captionsPage {
            layers.append(
                Layer(key: .captions, name: Self.captionsPage, page: page, time: t) { [contents, times] page in
                    try await page.set(contents.controls, contents.captionsValues)
                    try await page.setCaptions(ShownCaption.all(in: contents, times))
                })
        }
        return layers
    }

    private func layer(of scene: SceneItem, at time: Double) -> Layer {
        if scene.clip != nil {
            return Layer(key: .scene(scene.id), name: scene.name, page: Resources.ownPage, time: time) { page in
                try await page.setThings([.scene(scene)])
            }
        }
        return Layer(key: .scene(scene.id), name: scene.name, page: scene.page ?? "", time: time) { [contents] page in
            try await page.set(contents.controls, scene.values)
        }
    }

    /// A page that failed is not used again.
    private func picture(of layer: Layer) async throws -> CGImage {
        do {
            let page = try await page(for: layer)
            try await page.draw(layer.time)
            return try await page.picture()
        } catch {
            close(layer.key)
            try Task.checkCancellation()
            throw SceneFailure(scene: layer.name, moment: layer.time, message: error.localizedDescription)
        }
    }

    private func page(for layer: Layer) async throws -> ScenePage {
        if let page = open[layer.key]?.page { return page }
        let page = ScenePage(page: layer.page, folder: folder, width: contents.width, height: contents.height)
        do { open[layer.key] = (layer.name, page, try OffscreenWindow(page.view)) } catch {
            page.close()
            throw error
        }
        try await page.open()
        try await layer.fill(page)
        return page
    }

    private func close(_ key: Key) {
        guard let (name, page, window) = open.removeValue(forKey: key) else { return }
        let blocked = page.blocked.map { "\($0) was not loaded, since nothing comes from the internet." }
        for note in (page.errors + blocked).map({ SceneNote(scene: name, message: $0) }) where !notes.contains(note) {
            notes.append(note)
        }
        page.close()
        window.close()
    }
}
