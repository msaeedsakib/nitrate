import Foundation

/// A caption with the times at which it shows, in seconds from the start of the video.
struct ShownCaption: Hashable, Sendable {
    var text: String
    var from: Double
    var to: Double

    /// In the order in which they show, as a page expects them, also after the user has added and moved some.
    static func all(in contents: Contents, _ times: Times) -> [ShownCaption] {
        times.captions.sorted { $0.start < $1.start }.compactMap { placed in
            contents.captions.first { $0.id == placed.id }.map {
                ShownCaption(text: $0.text, from: placed.start, to: placed.end)
            }
        }
    }
}

/// A clip, a picture or a text for the app's own page, with the times at which it shows there.
struct ShownThing: Hashable, Encodable, Sendable {
    struct FontFile: Hashable, Encodable {
        var path: String
        var face: String
    }

    var id: String
    var type: Top.Kind
    var file: String?
    var text: String?
    var font: String?
    /// Where the font is, when the video's files hold it.
    var fontFile: FontFile?
    var size: Double?
    var color: String?
    var x: Double?
    var y: Double?
    /// A clip without a width fills the whole picture.
    var width: Double?
    var from: Double
    var to: Double
    /// How many seconds of a clip lie before `from`.
    var skip = 0.0

    /// The things on top of a video, in seconds from its start.
    static func all(in contents: Contents, _ times: Times, folder: URL) -> [ShownThing] {
        times.top.compactMap { placed in
            contents.top.first { $0.id == placed.id }.map { thing in
                ShownThing(
                    id: thing.id, type: thing.type, file: thing.file, text: thing.text, font: thing.font,
                    fontFile: thing.font.flatMap { Fonts.file(for: $0, in: folder) }.map(FontFile.init),
                    size: thing.size, color: thing.color, x: thing.x, y: thing.y, width: thing.width,
                    from: placed.start, to: placed.end, skip: placed.skip)
            }
        }
    }

    /// An own clip that is a scene, in seconds from the start of the uncut scene.
    static func scene(_ scene: SceneItem) -> ShownThing {
        ShownThing(id: scene.id, type: .clip, file: scene.clip, from: 0, to: scene.length)
    }
}
