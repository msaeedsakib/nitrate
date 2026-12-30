import Foundation
import MCP

extension AgentTools {
    static func saveVideo(_ model: AppModel) -> AgentTool {
        struct Saved: Encodable {
            let path: String
        }
        return AgentTool(
            name: "save_video",
            description: """
                Saves a video's current version as an MP4 file and gives the path of the file. Only for when the user has asked \
                for the file. It never replaces a file: when the name is taken, the new one gets a number. The call waits until \
                the file is made, which takes longer than the video lasts, and longer still when other jobs come first. When the \
                call breaks off, the save goes on, and get_video tells how it went.
                """,
            input: input(
                [
                    "video": video,
                    "path": [
                        "type": "string",
                        "description": """
                            The absolute path of a folder, where the file gets the video's name, or of a file that ends in .mp4. \
                            The folder has to exist. Without it the file goes into the folder that was used last, the first time \
                            Downloads.
                            """,
                    ],
                ], required: ["video"])
        ) { arguments, progress in
            let video = try arguments.video(model.library)
            let path: String? = try arguments.optional("path")
            guard video.current != nil else {
                throw ToolProblem(message: "The video is Not made yet. Nothing was saved.")
            }
            let place = place(of: video, at: path.map { URL(filePath: $0) } ?? model.line.lastFolder)
            let folder = place.deletingLastPathComponent()
            var isFolder = ObjCBool(false)
            guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue else {
                throw ToolProblem(message: "The folder \(folder.path) does not exist. Nothing was saved.")
            }
            let id = try model.line.save(video.id, to: place, keepsExisting: true).id
            let reports = Task {
                while let job = model.line.jobs.first(where: { $0.id == id }) {
                    progress.report(job.progress, job.state == .waiting ? "Waiting for its turn" : "Making the file")
                    try await Task.sleep(for: .seconds(1))
                }
            }
            defer { reports.cancel() }
            switch await model.line.outcome(of: id) {
            case .done(let job): return .json(Saved(path: (job.place ?? place).path))
            case .failed(let reason): throw ToolProblem(message: "The video was not saved. \(reason)")
            case .cancelled:
                throw ToolProblem(
                    message: "The user cancelled the save in Nitrate, or deleted the video. There is no file.")
            }
        }
    }

    /// Where the file goes when the agent gives a file or a folder.
    private static func place(of video: Video, at given: URL) -> URL {
        given.pathExtension.lowercased() == "mp4" ? given : given.appending(path: video.savedName)
    }
}
