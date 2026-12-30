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

        /// The files of the fonts of all texts by their families, where the video's files hold them. To look for one takes
        /// milliseconds, so the `known` ones are taken over.
        static func all(in contents: Contents, folder: URL, known: [String: FontFile] = [:]) -> [String: FontFile] {
            var files = known
            for family in Set(contents.top.compactMap(\.font)) where family != Fonts.system && files[family] == nil {
                files[family] = Fonts.file(for: family, in: folder).map(FontFile.init)
            }
            return files
        }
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
    static func all(in contents: Contents, _ times: Times, fonts: [String: FontFile]) -> [ShownThing] {
        times.top.compactMap { placed in
            contents.top.first { $0.id == placed.id }.map { thing in
                ShownThing(
                    id: thing.id, type: thing.type, file: thing.file, text: thing.text, font: thing.font,
                    fontFile: thing.font.flatMap { fonts[$0] }, size: thing.size, color: thing.color, x: thing.x,
                    y: thing.y, width: thing.width, from: placed.start, to: placed.end, skip: placed.skip)
            }
        }
    }

    /// An own clip that is a scene, in seconds from the start of the uncut scene.
    static func scene(_ scene: SceneItem) -> ShownThing {
        ShownThing(id: scene.id, type: .clip, file: scene.clip, from: 0, to: scene.length)
    }
}

/// A thing on top as the app's own page has drawn it.
struct DrawnThing: Hashable, Decodable, Sendable {
    var id: String
    /// In pixels of the video, from its upper left corner.
    var frame: CGRect
    /// How wide and high it is at least, wherever it stands, for every pixel of its `measure`. The lines of a text break near
    /// the edges of the video.
    var least: CGSize
}
