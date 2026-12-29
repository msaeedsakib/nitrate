import Foundation

/// The tools the agent gets.
@MainActor
enum AgentTools {
    static func all(_ model: AppModel) -> [AgentTool] {
        [
            listVideos(model)
        ]
    }

    private static func listVideos(_ model: AppModel) -> AgentTool {
        struct Listed: Encodable {
            let name: String
            let id: UUID
        }
        return AgentTool(
            name: "list_videos", description: "Lists the videos in Nitrate, newest first, each with its name and ID.",
            input: ["type": "object"]
        ) { _, _ in
            .json(model.library.videos.map { Listed(name: $0.name, id: $0.id) })
        }
    }
}
