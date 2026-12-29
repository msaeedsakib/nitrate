import AVFoundation
import Testing
import VideoToolbox

@testable import Nitrate

@MainActor @Suite(.serialized)
struct VideoFileTests {
    private let video: TestVideo
    /// Where the files go. Nothing else is in it.
    private let folder: URL
    private let file: URL

    init() throws {
        video = try TestVideo()
        folder = video.folder.appending(path: "saved", directoryHint: .isDirectory)
        file = folder.appending(path: "video.mp4")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    }

    private func make(
        _ scenes: [SceneItem], sounds: [Sound] = [], fps: Int = 30, progress: @escaping @MainActor (Double) -> Void = { _ in }
    ) async throws -> AVURLAsset {
        try Contents(width: 1080, height: 1920, fps: fps, scenes: scenes, sounds: sounds).write(to: video.version)
        return AVURLAsset(url: try await VideoFile.make(folder: video.version, to: file, progress: progress))
    }

    @Test(arguments: [30, 60])
    func everyFrameIsInItsPlace(fps: Int) async throws {
        // The first scene counts in the middle of the picture and the second along the bottom. The second one starts at 0.6.
        let start = fps * 6 / 10
        let end = fps
        let asset = try await make(
            [
                SceneItem(
                    name: "First", page: "count.html", length: 1,
                    values: ["fps": .number(Double(fps)), "bottom": .number(960)]),
                SceneItem(
                    name: "Second", page: "count.html", length: 1, overlap: 0.4,
                    values: ["fps": .number(Double(fps)), "first": .number(Double(start))]),
            ], fps: fps)

        let reader = try AVAssetReader(asset: asset)
        let provider = reader.outputProvider(
            for: AVAssetReaderTrackOutput(
                track: try await asset.loadTracks(withMediaType: .video)[0],
                outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]))
        try reader.start()
        var times: [CMTime] = []
        var first: [Int] = []
        var second: [Int] = []
        while let sample = try await provider.next() {
            try sample.withUnsafeSampleBuffer { sample in
                var picture: CGImage?
                VTCreateCGImageFromCVPixelBuffer(try #require(sample.imageBuffer), options: nil, imageOut: &picture)
                let shown = try #require(picture)
                times.append(sample.presentationTimeStamp)
                first.append(frameNumber(in: try #require(shown.cropping(to: CGRect(x: 0, y: 0, width: 1080, height: 960)))))
                second.append(frameNumber(in: shown))
            }
        }
        let frames = fps * 16 / 10
        #expect(times == (0..<frames).map { CMTime(value: CMTimeValue($0), timescale: CMTimeScale(fps)) })
        #expect(first == (0..<frames).map { $0 < end ? $0 : 0 })
        #expect(second == (0..<frames).map { $0 >= start ? $0 : 0 })
    }

    @Test(arguments: [0, 0.25], [44100, 48000])
    func aClickStandsAtItsMoment(cut: Double, rate: Int) async throws {
        // It is a tenth of a second into its file.
        try video.makeSound("click", (0..<rate / 5).map { $0 == rate / 10 ? 0.9 : 0 }, rate: rate)
        let asset = try await make(
            [
                SceneItem(name: "First", page: "strip.html", length: 1, cutEnd: cut),
                SceneItem(name: "Second", page: "strip.html", length: 1),
            ], sounds: [Sound(name: "Click", file: "/files/click.wav", scene: "Second", at: 0.3)])
        let samples = try await samples(of: asset)
        let loudest = try #require(samples.indices.max { abs(samples[$0]) < abs(samples[$1]) })
        #expect(abs(samples[loudest]) > 0.1)
        #expect(abs(Double(loudest) / 48000 - (1.4 - cut)) < 0.001)
    }

    @Test func aVideoWithoutSoundGetsASilentTrack() async throws {
        let asset = try await make([SceneItem(name: "Scene", page: "strip.html", length: 1)])
        let samples = try await samples(of: asset)
        #expect(samples.count == 48000)
        #expect(samples.allSatisfy { $0 == 0 })
        for kind in [AVMediaType.video, .audio] {
            let track = try #require(try await asset.loadTracks(withMediaType: kind).first)
            #expect(try await track.load(.timeRange) == CMTimeRange(start: .zero, duration: CMTime(value: 1, timescale: 1)))
        }
    }

    /// So long that the sound is still being written when the second scene breaks, one second after the start.
    private let breaking = [
        SceneItem(name: "Works", page: "strip.html", length: 0.5),
        SceneItem(name: "Breaks", page: "count.html", length: 60, values: ["breaks": .number(0.5)]),
    ]

    @Test func aSceneThatBreaksEndsIt() async throws {
        let failure = await #expect(throws: SceneFailure.self) { _ = try await make(breaking) }
        #expect(failure?.scene == "Breaks")
        #expect(failure?.moment == 0.5)
    }

    @Test(arguments: [true, false])
    func theFileThatWasThereStays(cancelled: Bool) async throws {
        let before = Data("The file that was there before.".utf8)
        try before.write(to: file)
        await #expect(throws: (any Error).self) {
            _ = try await make(breaking) { done in
                if cancelled, done > 0.01 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        #expect(try Data(contentsOf: file) == before)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["video.mp4"])
    }
}
