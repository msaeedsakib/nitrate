import Foundation
import MCP
import Testing

@testable import Nitrate

@MainActor
final class AgentToolsTests {
    private let home = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    private lazy var places = Places(home: home)
    private lazy var model = AppModel(places: places)

    deinit {
        try? FileManager.default.removeItem(at: home)
    }

    @discardableResult
    private func call(_ name: String, _ arguments: [String: Value]) async throws -> ToolAnswer {
        let tool = try #require(AgentTools.all(model).first { $0.name == name })
        return try await tool.run(Arguments(values: arguments), ToolProgress())
    }

    @Test func aVideoWithoutANameAndAShapeIsNotCreated() async throws {
        let problem = await #expect(throws: ToolProblem.self) { try await self.call("create_video", ["for": "Other"]) }
        #expect(problem?.message == "The video was not created. Missing: name, shape.")
        #expect(model.library.videos.isEmpty)
    }

    @Test func aFileOfTheAgentIsWriteProtectedAndGoesWithItsVideo() async throws {
        let file = home.appending(path: "Logo.png")
        let video = try model.library.create(NewVideo(name: "Vending machine", owner: .other, shape: .vertical))
        try Data("logo".utf8).write(to: file)
        try await call("add_files", ["video": .string(video.id.uuidString), "paths": [.string(file.path)]])

        let copy = video.folder.appending(path: "files/Logo.png")
        #expect(try Data(contentsOf: copy) == Data("logo".utf8))
        #expect(throws: CocoaError.self) { try FileHandle(forWritingTo: copy) }

        try await model.library.delete(video.id)
        #expect(model.library.videos.isEmpty)
        let trash = try #require(places.trash)
        try FileManager.default.moveItem(at: trash.appending(path: "Vending machine"), to: video.folder)
        #expect(Library(places: places).video(video.id)?.files == ["Logo.png"])
    }
}
