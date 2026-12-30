import Foundation
import MCP

/// The tools for voices, voice-overs and the times of their words.
extension AgentTools {
    static func listVoices(_ model: AppModel) -> AgentTool {
        AgentTool(
            name: "list_voices",
            description: """
                Lists the voices for make_voice_over, each with its ID and name: first the ones in the user's own Google \
                account, where `own` is true, then Google's.
                """,
            input: input([:])
        ) { _, _ in
            _ = try await ready(.voiceOver, model)
            return .json(try await model.models.google.voices())
        }
    }

    static func makeVoice(_ model: AppModel) -> AgentTool {
        AgentTool(
            name: "make_voice",
            description: """
                Has Google AI Studio make a new voice from a description, and gives its ID for make_voice_over. The voice then \
                stays in the user's Google account, and Nitrate cannot remove it.
                """,
            input: input(
                [
                    "name": ["type": "string", "description": "What the voice is called in the list of voices."],
                    "description": [
                        "type": "string", "description": "What the voice is like, such as age, accent, tone and pace.",
                    ],
                ], required: ["name", "description"])
        ) { arguments, progress in
            let google = try await ready(.voiceOver, model)
            let name: String = try arguments.required("name")
            guard !name.isBlank else { throw ToolProblem(message: "The name is empty. Nothing was made.") }
            let description: String = try arguments.required("description")

            progress.report(0, "Google is making the voice")
            return .json(try await model.models.google.makeVoice(name, description: description, with: google))
        }
    }

    static func makeVoiceOver(_ model: AppModel) -> AgentTool {
        AgentTool(
            name: "make_voice_over",
            description: """
                Has Google AI Studio speak a text, saves it as a WAV file in the video's media and gives its path. \
                get_word_times then gives the time of every word. A video for a channel whose identity says "no voice" gets no \
                voice-over, unless the user asked for one.
                """,
            input: input(
                [
                    "video": video, "name": mediaName,
                    "text": ["type": "string", "description": "What is spoken, and nothing else."],
                    "voice": [
                        "type": "string",
                        "description": """
                            The ID of a voice from list_voices. Without it the voice of the channel's identity is used, if it has \
                            one.
                            """,
                    ],
                    "language": [
                        "type": "string",
                        "description": """
                            The code of the language, such as en-US. Without it the language of the channel's identity is used, \
                            and without one of those Google goes by the text.
                            """,
                    ],
                    "mood": ["type": "string", "description": "How the text is spoken, such as \"curious and quick\"."],
                    "user_asked": ["type": "boolean", "description": "The user asked for a voice-over in this video."],
                ], required: ["video", "name", "text"])
        ) { arguments, progress in
            let video = try arguments.video(model.library)
            let identity = model.channels.identity(of: video.owner)
            var voice: String? = try arguments.optional("voice")
            var language: String? = try arguments.optional("language")
            switch identity?.voice {
            case .noVoice:
                guard try arguments.optional("user_asked") == true else {
                    throw ToolProblem(
                        message: "The channel's identity says \"no voice\". Nothing was made. If the user asked for a voice-over "
                            + "in this video, set `user_asked` to true and give a `voice`.")
                }
            case .voice(let id, _): if voice?.isBlank != false { voice = id }
            case nil: break
            }
            if language?.isBlank != false { language = identity?.language }

            let google = try await ready(.voiceOver, model)
            progress.report(0, "Google is making the voice-over")
            let voiceOver = try await VoiceOver.make(
                video: video, name: try arguments.mediaName(), text: try arguments.required("text"), voice: voice,
                language: language, mood: try arguments.optional("mood"), with: google, by: model.media)
            return .json(Made(path: voiceOver.path))
        }
    }

    static func getWordTimes(_ model: AppModel) -> AgentTool {
        AgentTool(
            name: "get_word_times",
            description: """
                Has Google AI Studio listen to a voice-over, a recording or a clip with sound, and gives every word with its \
                start and end in seconds from the start of the file.
                """,
            input: input(
                [
                    "file": [
                        "type": "string", "description": "The absolute path of a sound or a clip in a video's folder.",
                    ]
                ], required: ["file"])
        ) { arguments, progress in
            let google = try await ready(.wordTimes, model)
            let (file, _) = try file(arguments.required("file"), in: model.library)
            progress.report(0, "Google is listening")
            return .json(try await WordTimes.of(file, with: google, by: model.models.google))
        }
    }
}
