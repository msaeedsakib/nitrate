import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import Nitrate

@MainActor @Suite(.serialized)
struct StageTests {
    private let video: TestVideo

    init() throws {
        video = try TestVideo()
    }

    private func picture(_ contents: Contents, at t: Double) async throws -> CGImage {
        let stage = Stage(contents: contents, folder: video.version)
        defer { stage.close() }
        return try await stage.picture(at: t)
    }

    /// Makes `files/<name>.png` in one colour.
    private func makePicture(_ name: String, _ color: CGColor, width: Int, height: Int) throws {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(color)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let file = video.folder.appending(path: "files/\(name).png")
        let png = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(png, context.makeImage()!, nil)
        CGImageDestinationFinalize(png)
    }

    @Test func anOwnClipFillsThePicture() async throws {
        try await video.makeClip(frames: 30, fps: 30, width: 960, height: 540)
        let contents = Contents(
            width: 1080, height: 1920, fps: 30, scenes: [SceneItem(name: "clip", clip: "/files/clip.mp4", length: 1)])
        // Of the ten blocks along the bottom only the fifth is white. It ends in the middle of the clip.
        let shown = try await picture(contents, at: 16.0 / 30)
        #expect([190, 210, 530, 550].map { shown.color(x: $0, y: 1900) } == [.black, .white, .white, .black])
        #expect([(5, 5), (1075, 5), (5, 1500), (1075, 1500)].allSatisfy { shown.color(x: $0, y: $1) == .other })
    }

    @Test func aPictureOnTopHasItsPlaceAndWidth() async throws {
        try makePicture("logo", CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1), width: 200, height: 100)
        let contents = Contents(
            width: 1080, height: 1920, fps: 30, scenes: [SceneItem(name: "White", page: "strip.html", length: 1)],
            top: [Top(type: .picture, file: "/files/logo.png", x: 300, y: 500, width: 400, from: 0, to: 1)])
        let shown = try await picture(contents, at: 0)
        #expect([98, 102, 498, 502].map { shown.color(x: $0, y: 500) } == [.white, .red, .red, .white])
        #expect([398, 402, 598, 602].map { shown.color(x: 300, y: $0) } == [.white, .red, .red, .white])
    }

    /// Everything reaches to the right edge, and each begins further to the right than what is below it.
    @Test func eachCoversWhatIsBelowIt() async throws {
        try makePicture("yellow", CGColor(srgbRed: 1, green: 1, blue: 0, alpha: 1), width: 10, height: 10)
        try makePicture("blue", CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1), width: 10, height: 10)
        func scene(_ name: String, left: Double, _ color: String, length: Double, overlap: Double = 0) -> SceneItem {
            SceneItem(
                name: name, page: "strip.html", length: length, overlap: overlap,
                values: ["left": .number(left), "color": .text(color)])
        }
        let contents = Contents(
            width: 1080, height: 1920, fps: 30,
            scenes: [
                scene("Below", left: 200, "#ff0000", length: 9),
                scene("Above", left: 400, "#00ff00", length: 3, overlap: 1),
            ],
            captions: [Caption(text: "A caption", from: 8, to: 10.8)], captionsPage: "captions.html",
            top: [
                Top(type: .picture, file: "/files/yellow.png", x: 1080, y: 960, width: 1080, from: 8, to: 9),
                Top(type: .picture, file: "/files/blue.png", x: 1080, y: 960, width: 760, from: 8, to: 9),
            ])
        let shown = try await picture(contents, at: 8.5)
        #expect(
            [100, 300, 500, 600, 750, 900].map { shown.color(x: $0, y: 960) }
                == [.black, .red, .green, .yellow, .blue, .white])
    }

    /// Neither when adding up the lengths is off by a hair nor when a length was rounded to milliseconds.
    @Test(arguments: [([2, 2.9, 3], 117), ([4.467, 3], 134)])
    func aSceneIsNeverDrawnBeforeItsStart(lengths: [Double], firstFrame: Int) async throws {
        let scenes = lengths.enumerated().map { index, length in
            SceneItem(
                name: "Scene \(index)", page: "count.html", length: length, overlap: lengths.count > 2 ? 0.5 : 0,
                values: ["first": .number(Double(index * 500))])
        }
        let shown = try await picture(
            Contents(width: 1080, height: 1920, fps: 30, scenes: scenes), at: Double(firstFrame) / 30)
        #expect(frameNumber(in: shown) == (lengths.count - 1) * 500)
    }

    @Test func theCaptionsPageGetsTheTimesAfterCuts() async throws {
        let contents = Contents(
            width: 1080, height: 1920, fps: 30,
            scenes: [
                SceneItem(name: "First", page: "strip.html", length: 3, values: ["color": .text("#ff0000")]),
                SceneItem(name: "Cut", page: "strip.html", length: 6, cutStart: 1, values: ["color": .text("#ff0000")]),
            ],
            captions: [
                Caption(text: "In the cut and after it", scene: "Cut", from: 0.5, to: 2),
                Caption(text: "After it", scene: "Cut", from: 3, to: 4.5),
            ],
            captionsPage: "captions.html")
        let shown = try await picture(contents, at: 0)
        #expect(
            [298, 302, 398, 402, 498, 502, 648, 652].map { shown.color(x: $0, y: 960) }
                == [.red, .white, .white, .red, .red, .white, .white, .red])
    }
}

private enum Color {
    case black, white, red, green, blue, yellow, other
}

extension CGImage {
    /// The point is counted from the upper left corner.
    fileprivate func color(x: Int, y: Int) -> Color {
        let context = CGContext(
            data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.draw(self, in: CGRect(x: -x, y: y + 1 - height, width: width, height: height))
        let bytes = context.data!.assumingMemoryBound(to: UInt8.self)
        return switch (0..<3).map({ bytes[$0] < 30 ? 0 : bytes[$0] > 225 ? 1 : 2 }) {
        case [0, 0, 0]: .black
        case [1, 1, 1]: .white
        case [1, 0, 0]: .red
        case [0, 1, 0]: .green
        case [0, 0, 1]: .blue
        case [1, 1, 0]: .yellow
        default: .other
        }
    }
}
