import Foundation
import MCP
import UniformTypeIdentifiers

/// The tools that have Google make parts of a video.
extension AgentTools {
    struct Made: Encodable {
        let path: String
    }

    static func makePicture(_ model: AppModel) -> AgentTool {
        AgentTool(
            name: "make_picture",
            description: """
                Has Google AI Studio make a picture from a description, saves it in the video's media and gives its path. With \
                `references` it follows other pictures. With `change` it makes a changed copy of a picture.
                """,
            input: input(
                [
                    "video": video, "name": mediaName,
                    "description": ["type": "string", "description": "What the picture shows, or what is changed."],
                    "references": [
                        "type": "array", "items": ["type": "string"],
                        "description": "The absolute paths of pictures in the video's folder.",
                    ],
                    "change": ["type": "string", "description": "The absolute path of a picture in the video's folder."],
                    "shape": [
                        "type": "string",
                        "enum": [
                            "1:1", "2:3", "3:2", "3:4", "4:3", "4:5", "5:4", "9:16", "16:9", "21:9", "1:4", "4:1", "1:8", "8:1",
                        ],
                        "description": "Width to height. Without it Google chooses.",
                    ],
                    "transparent": ["type": "boolean", "description": "Whether the background is transparent."],
                ], required: ["video", "name", "description"])
        ) { arguments, progress in
            let google = try await ready(.pictures, model)
            let video = try arguments.video(model.library)
            let name = try arguments.mediaName()
            var text: String = try arguments.required("description")
            let change = try arguments.optional("change").map { try file($0, in: video) }
            let references = try (arguments.optional("references") ?? []).map { try file($0, in: video) }
            if change != nil, !references.isEmpty {
                text += "\n\nThe first picture is the one to change. The others are references."
            }
            var format: [String: Value] = ["type": "image"]
            if let shape: String = try arguments.optional("shape") { format["aspect_ratio"] = .string(shape) }
            if try arguments.optional("transparent") == true {
                format["background"] = "transparent"
                format["mime_type"] = "image/png"
            }
            var inputs: [MediaRequest.Input] = []
            for picture in (change.map { [$0] } ?? []) + references { inputs.append(try await .read(picture, as: .image)) }

            progress.report(0, "Google is making the picture")
            let picture = try await model.media.make(
                MediaRequest(model: google, text: text, inputs: inputs, format: format), name: name, for: video.id)
            return .json(Made(path: picture.path))
        }
    }

    static func makeClip(_ model: AppModel) -> AgentTool {
        AgentTool(
            name: "make_clip",
            description: """
                Has Google AI Studio make a clip with sound from a description, saves it in the video's media and gives its \
                path. With `start` it starts from a picture. With `change` it makes a changed copy of a clip. \(aboutWaiting)
                """,
            input: input(
                [
                    "video": video, "name": mediaName,
                    "description": ["type": "string", "description": "What happens in the clip, or what is changed."],
                    "seconds": seconds(clipLengths, "How long the clip is."),
                    "shape": ["type": "string", "enum": ["vertical", "horizontal"], "description": "9:16 or 16:9."],
                    "start": ["type": "string", "description": "The absolute path of a picture in the video's folder."],
                    "change": [
                        "type": "string",
                        "description": "The absolute path of a clip in the video's folder. Not together with `start`.",
                    ],
                ], required: ["video", "name", "description", "seconds", "shape"])
        ) { arguments, progress in
            let google = try await ready(.clips, model)
            let video = try arguments.video(model.library)
            let name = try arguments.mediaName()
            let text: String = try arguments.required("description")
            let seconds = try arguments.seconds(clipLengths, "A clip can be made with")
            let shape: Shape = try arguments.required("shape")
            let start = try arguments.optional("start").map { try file($0, in: video) }
            let change = try arguments.optional("change").map { try file($0, in: video) }
            let (task, input): (String, MediaRequest.Input?) =
                switch (start, change) {
                case (nil, nil): ("text_to_video", nil)
                case (let start?, nil): ("image_to_video", try await .read(start, as: .image))
                case (nil, let change?): ("edit", try await .read(change, as: .movie))
                default:
                    throw ToolProblem(message: "`start` and `change` cannot be given together. Nothing was made.")
                }
            var request = clip(google, text, input, task: task, seconds: seconds, total: seconds)
            request.format?["aspect_ratio"] = shape == .vertical ? "9:16" : "16:9"

            progress.report(0, "Google is making the clip")
            return .json(Made(path: try await model.media.makeInBackground(request, name: name, for: video.id).path))
        }
    }

    static func extendClip(_ model: AppModel) -> AgentTool {
        AgentTool(
            name: "extend_clip",
            description: """
                Has Google AI Studio go on with a clip after its end, and gives the path of a new clip that holds both and is up \
                to \(longestClip) seconds long. It is saved in the media of the same video, with the clip's name and a number. \
                \(aboutWaiting)
                """,
            input: input(
                [
                    "clip": ["type": "string", "description": "The absolute path of a clip in a video's folder."],
                    "description": ["type": "string", "description": "How the clip goes on."],
                    "seconds": seconds(extensions, "How many seconds are added."),
                ], required: ["clip", "description", "seconds"])
        ) { arguments, progress in
            let google = try await ready(.clips, model)
            let (file, video) = try file(arguments.required("clip"), in: model.library)
            let text: String = try arguments.required("description")
            let seconds = try arguments.seconds(extensions, "A clip can be extended by")
            let input = try await MediaRequest.Input.read(file, as: .movie)
            let length = try await OwnFile.length(file)
            // The sound of a clip can end some hundredths of a second after its picture.
            let most = Int(Double(longestClip) + 0.1 - length)
            guard seconds <= most else {
                let possible =
                    most < extensions.lowerBound
                    ? "cannot be extended" : "can be extended by \(extensions.lowerBound) to \(most) seconds"
                throw ToolProblem(
                    message: "The clip is \(length.formatted(.number.precision(.fractionLength(0...1)))) seconds long, and an "
                        + "extended one can have up to \(longestClip). This one \(possible). Nothing was made.")
            }
            let request = clip(google, text, input, task: "extend", seconds: seconds, total: seconds + Int(length.rounded(.up)))

            progress.report(0, "Google is extending the clip")
            let new = try await model.media.makeInBackground(request, name: nameWithoutNumber(of: file), for: video.id)
            return .json(Made(path: new.path))
        }
    }

    static func makeMusic(_ model: AppModel) -> AgentTool {
        AgentTool(
            name: "make_music",
            description: """
                Has Google AI Studio make a piece of music from a description, saves it in the video's media and gives its path. \
                From \(shortestMusic) seconds on, Google does not always meet the length exactly. Shorter music is cut out of \
                \(shortestMusic) seconds and fades out at its end. \(aboutWaiting)
                """,
            input: input(
                [
                    "video": video, "name": mediaName,
                    "description": ["type": "string", "description": "What the music is like."],
                    "seconds": seconds(musicLengths, "How long the music is."),
                    "singing": ["type": "boolean", "description": "Whether there is singing in it."],
                ], required: ["video", "name", "description", "seconds", "singing"])
        ) { arguments, progress in
            let google = try await ready(.music, model)
            let video = try arguments.video(model.library)
            let name = try arguments.mediaName()
            let text: String = try arguments.required("description")
            let seconds = try arguments.seconds(musicLengths, "Music can be made with")
            let singing: Bool = try arguments.required("singing")
            // Google has no field for the length and the singing.
            let request = MediaRequest(
                model: google,
                text: """
                    \(text)

                    Length: \(max(seconds, shortestMusic)) seconds. \(singing ? "With vocals." : "Instrumental only, no vocals.")
                    """,
                format: ["type": "audio", "mime_type": "audio/wav"])

            progress.report(0, "Google is making the music")
            let music = try await model.media.makeInBackground(
                request, name: name, cutTo: seconds < shortestMusic ? seconds : nil, for: video.id)
            return .json(Made(path: music.path))
        }
    }

    // MARK: Requests

    private static let clipLengths = 3...15
    private static let extensions = 3...10
    private static let longestClip = 30
    private static let musicLengths = 30...300
    /// Google makes nothing shorter.
    private static let shortestMusic = 45

    /// The model for a kind of media, or the reason why nothing can be made.
    static func ready(_ kind: ModelKind, _ model: AppModel) async throws -> String {
        await model.models.load()
        if let why = model.models.why(kind) { throw ToolProblem(message: "\(why) Nothing was made.") }
        return model.models.model(for: kind)!
    }

    private static func clip(
        _ model: String, _ text: String, _ input: MediaRequest.Input?, task: String, seconds: Int, total: Int
    ) -> MediaRequest {
        var format: [String: Value] = ["type": "video", "duration": .string("\(seconds)s")]
        // Google gives clips of more than 4 MB only by way of a file, which it does not keep as long as the rest.
        if total > 10 { format["delivery"] = "uri" }
        return MediaRequest(
            model: model, text: text, inputs: input.map { [$0] } ?? [], format: format,
            settings: ["video_config": ["task": .string(task)]])
    }

    private static func file(_ path: String, in video: Video) throws -> URL {
        let file = try file(path)
        guard video.holds(file) else {
            throw ToolProblem(message: "\(path) is not in this video's folder. add_files copies files there. Nothing was made.")
        }
        return file
    }

    /// A file in the folder of any video, and that video.
    static func file(_ path: String, in library: Library) throws -> (URL, Video) {
        let file = try file(path)
        guard let video = library.videos.first(where: { $0.holds(file) }) else {
            throw ToolProblem(message: "\(path) is not in the folder of a video in Nitrate. Nothing was made.")
        }
        return (file, video)
    }

    private static func file(_ path: String) throws -> URL {
        guard FileManager.default.fileExists(atPath: path) else {
            throw ToolProblem(message: "\(path) does not exist. Nothing was made.")
        }
        return URL(filePath: path)
    }

    /// The name of a file without the number it got because its name was taken, so that the next one gets the next number.
    private static func nameWithoutNumber(of file: URL) -> String {
        let name = file.deletingPathExtension().lastPathComponent
        guard let numbered = name.wholeMatch(of: /(.+) \d+/) else { return name }
        let first = file.deletingLastPathComponent().appending(path: "\(numbered.1).\(file.pathExtension)")
        return FileManager.default.fileExists(atPath: first.path) ? String(numbered.1) : name
    }

    // MARK: Arguments

    private static let aboutWaiting = """
        The call waits until it is finished, which can take some minutes. When the call breaks off, the work goes on, and \
        get_video gives the path later.
        """
    static let mediaName: Value = [
        "type": "string", "description": "The file's name, without an ending. When it is taken, the file gets a number.",
    ]

    private static func seconds(_ limits: ClosedRange<Int>, _ description: Value) -> Value {
        [
            "type": "integer", "minimum": .int(limits.lowerBound), "maximum": .int(limits.upperBound),
            "description": description,
        ]
    }
}

extension Arguments {
    /// The name for a piece of media. An ending is taken off, since the file gets that of its real type.
    func mediaName() throws -> String {
        let given: String = try required("name")
        let name = given.replacing(/\.(png|jpe?g|webp|mp4|mov|wav|mp3|m4a)$/.ignoresCase(), with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.utf8.count <= 200 else {
            throw ToolProblem(message: "The name is \(name.isEmpty ? "empty" : "too long"). Nothing was made.")
        }
        return name
    }

    fileprivate func seconds(_ limits: ClosedRange<Int>, _ what: String) throws -> Int {
        let given: Double = try required("seconds")
        guard let seconds = Int(exactly: given), limits.contains(seconds) else {
            throw ToolProblem(
                message: "\(what) \(limits.lowerBound) to \(limits.upperBound) whole seconds. Nothing was made.")
        }
        return seconds
    }
}

extension Video {
    /// Whether a file is in the video's folder, also by way of a link.
    fileprivate func holds(_ file: URL) -> Bool {
        file.resolvingSymlinksInPath().path.hasPrefix(folder.resolvingSymlinksInPath().path + "/")
    }
}
