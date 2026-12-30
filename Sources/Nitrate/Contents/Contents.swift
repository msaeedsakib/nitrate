import Foundation

/// What a version holds, as it stands in the `video.json` of its folder. All times are in seconds.
struct Contents: Hashable, Codable, Sendable {
    var width: Int
    var height: Int
    var fps: Int
    /// The controls for the whole video, with their present value.
    @Omitted var controls: [Control] = []
    var scenes: [SceneItem]
    @Omitted var sounds: [Sound] = []
    @Omitted var captions: [Caption] = []
    var captionsPage: String?
    @Omitted var captionsValues: [String: ControlValue] = [:]
    @Omitted var top: [Top] = []

    static func read(_ folder: URL) throws -> Contents {
        try JSONDecoder().decode(Contents.self, from: Data(contentsOf: file(in: folder)))
    }

    func write(to folder: URL) throws {
        try JSONFile.encoder.encode(self).write(to: Self.file(in: folder), options: .atomic)
    }

    static func file(in folder: URL) -> URL {
        folder.appending(path: "video.json")
    }

    /// Gives everything without an `id` of its own a new one. They are random, so that the `id` of something that was
    /// removed does not come back.
    mutating func giveIDs() {
        let characters = "abcdefghijklmnopqrstuvwxyz0123456789"
        var taken: Set<String> = []
        func give(_ parts: inout [some Part], _ letter: String) {
            for index in parts.indices {
                if !parts[index].id.isEmpty, taken.insert(parts[index].id).inserted { continue }
                repeat {
                    parts[index].id = letter + String((0..<6).map { _ in characters.randomElement()! })
                } while !taken.insert(parts[index].id).inserted
            }
        }
        give(&scenes, "s")
        give(&sounds, "a")
        give(&captions, "c")
        give(&top, "t")
    }
}

/// Something with an `id` that is unique in the video, and empty as long as the app has not given it one.
protocol Part: Equatable {
    var id: String { get set }
}

struct SceneItem: Hashable, Codable, Sendable, Part {
    @Omitted var id = ""
    var name: String
    /// The page that draws the scene. An own clip has none.
    var page: String?
    /// The user's clip that fills the scene.
    var clip: String?
    @Volume var volume = 1
    var length: Double
    @Omitted var overlap = 0.0
    @Omitted var cutStart = 0.0
    @Omitted var cutEnd = 0.0
    @Omitted var values: [String: ControlValue] = [:]
}

struct Sound: Hashable, Codable, Sendable, Part {
    @Omitted var id = ""
    var name: String
    var file: String
    /// The name of the scene it belongs to. Without one it belongs to the whole video.
    var scene: String?
    var at: Double
    @Volume var volume = 1
    @Omitted var cutStart = 0.0
    @Omitted var cutEnd = 0.0
}

struct Caption: Hashable, Codable, Sendable, Part {
    @Omitted var id = ""
    var text: String
    var scene: String?
    var from: Double
    var to: Double
}

/// A clip, a picture or a text of the user that lies over the scenes.
struct Top: Hashable, Codable, Sendable, Part {
    enum Kind: String, Codable {
        case clip, picture, text
    }

    @Omitted var id = ""
    var type: Kind
    var file: String?
    var text: String?
    var font: String?
    var size: Double?
    var color: String?
    /// The place of its centre, in pixels of the video.
    var x: Double
    var y: Double
    var width: Double?
    var scene: String?
    var from: Double
    var to: Double
    @Omitted var cutStart = 0.0
    @Volume var volume = 1
}
