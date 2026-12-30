import Foundation
import MCP

extension AgentTools {
    static func startChange(_ model: AppModel) -> AgentTool {
        struct Started: Encodable {
            let folder: String
            let about: String
            let channel: ChannelAnswer?
        }
        return AgentTool(
            name: "start_change",
            description: """
                Makes a new working folder for a video and gives its path. It holds the current version with the user's edits, \
                and the answer says which fields of video.json those are. For a video that is Not made yet it holds only the \
                links to the video's files and media. create_video has given the first one already. A channel video comes with \
                the channel's identity; the user's request wins over it.
                """,
            input: input(["video": video], required: ["video"])
        ) { arguments, _ in
            let video = try arguments.video(model.library)
            let folder = try model.library.startWork(video.id)
            let about =
                video.current == nil ? emptyFolder : "The working folder holds the current version. \(aboutEdits)"
            return .json(Started(folder: folder.path, about: about, channel: ChannelAnswer(video.owner, model)))
        }
    }

    static func look(_ model: AppModel) -> AgentTool {
        AgentTool(
            name: "look",
            description: """
                Shows 1 to 16 moments of a video side by side in one picture, each marked with its time, and says what went \
                wrong in the pages. The picture is what a saved video would show. A scene can be looked at alone as soon as it \
                is in video.json, also while the rest is not finished.
                """,
            input: input(
                [
                    "video": video,
                    "folder": [
                        "type": "string",
                        "description": "The path of the video's working folder. Without it the current version is shown.",
                    ],
                    "scene": [
                        "type": "string",
                        "description": """
                            The name of a scene, which is then shown alone: uncut, over black, without captions and things on \
                            top. Without it the whole video is shown.
                            """,
                    ],
                    "moments": [
                        "type": "array", "items": ["type": "number"], "minItems": .int(Look.limits.lowerBound),
                        "maxItems": .int(Look.limits.upperBound),
                        "description": "Times in seconds, from the start of the video, or of the uncut scene when one is named.",
                    ],
                ], required: ["video", "moments"])
        ) { arguments, _ in
            let video = try arguments.video(model.library)
            let path: String? = try arguments.optional("folder")
            let scene: String? = try arguments.optional("scene")
            let moments: [Double] = try arguments.required("moments")
            let folder: URL
            if let path {
                folder = URL(filePath: path, directoryHint: .isDirectory)
                _ = try model.library.work(at: folder, of: video.id)
            } else if let current = model.library.currentFolder(video.id) {
                folder = current
            } else {
                throw ToolProblem(
                    message: "The video is Not made yet, so it has no version to look at. Give the path of its working folder "
                        + "as `folder`.")
            }
            let contents = try contents(in: folder, for: scene, video.shape)
            let (picture, errors) = try await Look.sheet(folder: folder, contents: contents, scene: scene, moments: moments)
            return .picture(picture, errors.isEmpty ? "No page had an error." : errors.joined(separator: "\n"))
        }
    }

    static func handOver(_ model: AppModel) -> AgentTool {
        AgentTool(
            name: "hand_over",
            description: """
                Checks a video's working folder and makes it the video's current version. Every scene and the captions page is \
                drawn at several moments, forwards and backwards. When something is broken, the answer names everything that is, \
                nothing changes for the user, and the folder stays open to be handed over again. Of a change only what is \
                different from what the working folder began with is taken over. What the user edited meanwhile stays, and the \
                answer names what was dropped or kept against the change. Once it is taken in, the folder is closed, and the \
                next change begins with start_change.
                """,
            input: input(
                [
                    "video": video,
                    "folder": ["type": "string", "description": "The path of the video's working folder."],
                ], required: ["video", "folder"])
        ) { arguments, progress in
            let path: String = try arguments.required("folder")
            let folder = URL(filePath: path, directoryHint: .isDirectory)
            let video = try open(arguments.required("video"), folder, model.library)
            let checked = await HandOver.check(folder: folder, video: video, progress: progress)
            try Task.checkCancellation()
            guard let contents = checked.contents, checked.problems.isEmpty else {
                let problems = checked.problems.map { "- \($0)" }.joined(separator: "\n")
                throw ToolProblem(message: "Not taken in. The working folder is still open. This is broken:\n\(problems)")
            }
            guard try open(video.id, folder, model.library).shape == video.shape else {
                throw ToolProblem(message: "Not taken in. The video got another shape while the working folder was checked.")
            }
            let taken = try takeIn(video.id, folder, contents, checked, model.library)
            var answer = "Taken in. The working folder is closed. \(nextChange)"
            if try model.library.existing(video.id).kind == .short,
                Times(taken.contents).length > longestShort + Frames.tolerance
            {
                answer += "\nThe video is a Short and longer than 3 minutes. YouTube will treat it as a normal video."
            }
            if taken.told.isEmpty { return .text(answer) }
            let differences = taken.told.map { "- \($0)" }.joined(separator: "\n")
            return .text("\(answer)\nThis is not as it was handed over:\n\(differences)")
        }
    }

    /// In seconds. YouTube still takes a video of exactly this length as a Short.
    private static let longestShort = 180.0

    /// Makes the next version. When the agent started from something, its change is merged with what the user has now. Gives
    /// the contents of the version and what the agent has to know about the merge.
    private static func takeIn(
        _ id: UUID, _ folder: URL, _ contents: Contents, _ checked: Checked, _ library: Library
    ) throws -> Merged {
        library.beforeTakingIn.forEach { $0(id) }
        var merged = Merged(contents: contents, told: [])
        if let start = try library.work(at: folder, of: id).start {
            merged = HandOver.merge(
                start: start, agent: contents, given: checked.given,
                user: try library.currentFolder(id).map(Contents.read) ?? start, controls: checked.controls,
                lengths: checked.lengths)
        }
        if merged.contents.scenes.isEmpty {
            throw ToolProblem(
                message: "Not taken in. No scene would be left, since the user removed the ones that were kept. "
                    + "Begin the change again with start_change.")
        }
        try library.takeIn(id, folder: folder, contents: merged.contents)
        return merged
    }

    /// The video, when this working folder can be handed over for it. Asked again after the check, since the video can change
    /// while it runs.
    private static func open(_ id: UUID, _ folder: URL, _ library: Library) throws -> Video {
        let video = try library.existing(id)
        let work = try library.work(at: folder, of: id)
        if work.closed {
            throw ToolProblem(message: "This working folder was taken in and is closed. \(nextChange)")
        }
        guard work.base == video.current else {
            throw ToolProblem(
                message: "Not taken in. The video has changed since this working folder was made: another change was taken in, "
                    + "or the user went back to an older version. Begin the change again with start_change. This folder stays "
                    + "as it is.")
        }
        return video
    }

    // MARK: What the agent is told about a working folder

    private static let nextChange = "The next change begins with start_change."

    static let emptyFolder = """
        The working folder holds only the links `files` and `media` to the video's files and media. The video.json goes there.
        """
    static let aboutEdits = """
        In its video.json these fields hold edits of the user: `cutStart` and `cutEnd` of a scene or sound, the seconds cut off \
        at its start and end; `values` of a scene and `captionsValues`, the controls that were changed; scenes with `clip`, the \
        user's own clips; and `top`, the clips, pictures and texts over the scenes. Left out, they stay as they are. Another \
        value changes them, and 0 takes a cut away. A thing in `top` or a scene with `clip` is removed by leaving it out of a \
        list that is there and has `id`s. An `id` stays with its part.
        """

    // MARK: Reading a video.json that is not finished

    /// What is needed to look at one scene or at the whole video.
    private static func contents(in folder: URL, for scene: String?, _ shape: Shape) throws -> Contents {
        guard var data = try? Data(contentsOf: Contents.file(in: folder)) else {
            throw ToolProblem(message: "There is no video.json in \(folder.path) yet.")
        }
        if let scene { data = try only(scene, of: data) }
        let problems = Contents.problems(in: data, shape: shape)
        guard problems.isEmpty else {
            throw ToolProblem(message: problems.map(\.words).joined(separator: "\n"))
        }
        return try JSONDecoder().decode(Contents.self, from: data)
    }

    /// Leaves out what one scene does not need. The other scenes only keep their places, so that a problem names the right
    /// number.
    private static func only(_ scene: String, of data: Data) throws -> Data {
        guard var video = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let scenes = video["scenes"] as? [Any]
        else { return data }
        let names = scenes.map { ($0 as? [String: Any])?["name"] as? String }
        guard names.contains(scene) else { throw ToolProblem.noScene(scene, among: names.compactMap(\.self)) }
        video = video.filter { ["width", "height", "fps", "controls"].contains($0.key) }
        video["scenes"] = scenes.indices.map { index in
            names[index] == scene ? scenes[index] : ["name": "\(scene) \(index)", "page": "index.html", "length": 1]
        }
        return try JSONSerialization.data(withJSONObject: video)
    }
}
