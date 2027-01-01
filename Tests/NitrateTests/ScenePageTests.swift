import Testing
import WebKit

@testable import Nitrate

@MainActor @Suite(.serialized)
struct ScenePageTests {
    private let video: TestVideo

    init() throws {
        video = try TestVideo()
    }

    private func open(_ page: String, _ use: (ScenePage) async throws -> Void) async throws {
        let scene = ScenePage(page: page, folder: video.version, width: 1080, height: 1920)
        let window = try OffscreenWindow(scene.view)
        defer {
            scene.close()
            window.close()
        }
        try await scene.open()
        try await use(scene)
    }

    /// The numbers of the frames the scene shows when it is moved to the given ones.
    private func shown(_ page: String, _ frames: [Int], fps: Double = 30) async throws -> [Int] {
        var shown: [Int] = []
        try await open(page) { scene in
            for frame in frames {
                try await scene.draw(Double(frame) / fps)
                shown.append(frameNumber(in: try await scene.picture()))
            }
        }
        return shown
    }

    /// As macOS does when the app's main window enters or leaves full screen.
    @Test func itsWindowCannotBeMovedOntoTheScreen() throws {
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 1080, height: 1920))
        let offscreen = try OffscreenWindow(view)
        defer { offscreen.close() }
        let window = try #require(view.window)
        window.setFrame(NSRect(x: 240, y: 0, width: 1080, height: 1920), display: false)
        #expect(!NSScreen.screens.contains { $0.frame.intersects(window.frame) })
        #expect(window.frame.size == view.frame.size)
    }

    @Test func nothingComesFromTheInternetOrFromOutsideTheFolder() async throws {
        try Data("secret".utf8).write(to: video.folder.deletingLastPathComponent().appending(path: "outside.txt"))
        try Data("a note".utf8).write(to: video.folder.appending(path: "files/note.txt"))
        try await open("loads.html") { scene in
            let loaded = try await scene.view.callAsyncJavaScript("return loaded", contentWorld: .page) as? [String: Any]
            #expect(loaded?["internet"] is NSNull)
            #expect(loaded?["outside"] is NSNull)
            #expect(loaded?["linked"] as? String == "a note")
            #expect(
                Set(scene.blocked) == [
                    "https://nowhere.invalid/data.json", "https://nowhere.invalid/style.css",
                    "https://nowhere.invalid/font.woff2",
                ])
        }
    }

    @Test(arguments: ["css.html", "animate.html"])
    func animationsMoveToAnyMoment(page: String) async throws {
        let frames = Array(0..<70) + Array(0..<70).reversed() + [69, 40, 3, 65, 33, 12]
        #expect(try await shown(page, frames) == frames)
    }

    @Test(arguments: ["footage.html", "painted-footage.html"])
    func footageShowsTheFrameAskedFor(page: String) async throws {
        try await video.makeClip(frames: 45, fps: 30)
        let frames = [3] + Array(0..<45) + [44, 7, 30, 0]
        #expect(try await shown(page, frames) == frames)
    }

    @Test func webGPUShowsTheFrameJustDrawn() async throws {
        let frames = Array(0..<30) + [500, 2, 1023, 0]
        #expect(try await shown("webgpu.html", frames) == frames)
    }

    @Test func aChangedControlShowsAndAClickLeadsToIt() async throws {
        try await open("letters.html") { scene in
            #expect(scene.controls == [Control(name: "headline", label: "Headline", type: .text, value: .text("I"))])
            #expect(scene.errors == ["control 2 \"size\": `min` is missing.", "control 2 \"size\": `max` is missing."])

            try await scene.draw(0)
            #expect(try await scene.hit(at: CGPoint(x: 540, y: 400)) == .control("headline"))
            #expect(try await scene.hit(at: CGPoint(x: 540, y: 1200)) == .something)
            #expect(try await scene.hit(at: CGPoint(x: 360, y: 400)) == .nothing)

            let before = try await scene.picture()
            #expect((before.width, before.height) == (1080, 1920))
            try await scene.set("headline", .text("H"))
            try await scene.draw(0)
            #expect(try await scene.picture().dataProvider?.data != before.dataProvider?.data)
        }
    }
}
