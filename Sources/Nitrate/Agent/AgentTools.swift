import Foundation
import MCP

/// The tools the agent gets.
@MainActor
enum AgentTools {
    static func all(_ model: AppModel) -> [AgentTool] {
        [
            getGuidance, listVideos(model), getVideo(model), createVideo(model), updateVideo(model), addFiles(model),
            startChange(model), look(model), handOver(model), saveVideo(model), listStyles(model), listChannels(model),
            updateIdentity(model), getPostOptions(model), updatePost(model), postVideo(model), updateOnYouTube(model),
            makePicture(model), makeClip(model), extendClip(model), makeVoiceOver(model), listVoices(model), makeVoice(model),
            makeMusic(model), getWordTimes(model),
        ]
    }

    private static let getGuidance = AgentTool(
        name: "get_guidance",
        description: "Gives the guidance: what a video's folder and its scenes have to be like for the app to work with them.",
        input: input([:])
    ) { _, _ in
        .text(Resources.guidance)
    }

    private static func listStyles(_ model: AppModel) -> AgentTool {
        AgentTool(
            name: "list_styles",
            description: """
                Lists the user's styles: each one's name, a line that says what it looks like, and the path of an example \
                picture when it has one. A style is direction, not a template.
                """,
            input: input([:])
        ) { _, _ in
            .json(model.styles.list.map { StyleAnswer($0, model.styles) })
        }
    }

    /// The JSON schema of a tool's arguments.
    static func input(_ arguments: [String: Value], required: [Value] = []) -> Value {
        ["type": "object", "properties": .object(arguments), "required": .array(required)]
    }
}
