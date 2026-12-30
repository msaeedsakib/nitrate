import CoreGraphics
import Testing

@testable import Nitrate

@MainActor @Suite(.serialized)
struct LookTests {
    private let video: TestVideo

    init() throws {
        video = try TestVideo()
    }

    /// The second scene counts from 500 on and breaks after a second and a half.
    private let contents = Contents(
        width: 1080, height: 1920, fps: 30,
        scenes: [
            SceneItem(name: "First", page: "count.html", length: 2, cutStart: 0.5),
            SceneItem(name: "Second", page: "count.html", length: 2, values: ["first": .number(500), "breaks": .number(1.5)]),
        ])

    private func look(_ scene: String? = nil, at moments: [Double]) async throws -> (numbers: [Int], errors: [String]) {
        let (sheet, errors) = try await Look.sheet(
            folder: video.version, contents: contents, scene: scene, moments: moments)
        let grid = LookGrid(count: moments.count, width: 1080, height: 1920)
        let numbers = try moments.indices.map { index in
            let place = grid.place(index)
            let picture = CGRect(
                x: place.minX, y: Double(sheet.height) - place.maxY, width: place.width, height: place.height)
            return frameNumber(in: try #require(sheet.cropping(to: picture)))
        }
        return (numbers, errors)
    }

    @Test func aSheetShowsEveryMomentAndWhatWentWrong() async throws {
        let whole = try await look(at: [0, 1.4, 1.52, 3.1])
        #expect(whole.numbers.prefix(3) == [15, 57, 500])
        let error = try #require(whole.errors.first)
        #expect(whole.errors.count == 1)
        #expect(error.hasPrefix("At 3.1 s, in the scene \"Second\", 1.6 s from its uncut start: Error: It broke."))

        let alone = try await look("First", at: [0, 1.9])
        #expect(alone.numbers == [0, 57])
        #expect(alone.errors.isEmpty)
    }

    @Test func aSheetHas1To16Moments() async throws {
        let sixteen = (0..<16).map { Double($0) / 10 }
        #expect(try await look("First", at: [1]).numbers == [30])
        #expect(try await look("First", at: sixteen).numbers == (0..<16).map { $0 * 3 })
        for moments in [[], sixteen + [1.6]] {
            let problem = await #expect(throws: ToolProblem.self) { _ = try await look("First", at: moments) }
            #expect(problem?.message == "`moments` takes 1 to 16 moments, and there are \(moments.count).")
        }
    }
}
