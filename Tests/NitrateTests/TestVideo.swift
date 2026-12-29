import AVFoundation

@testable import Nitrate

/// A video's folder in a temporary one, with the test scenes in its version 1.
final class TestVideo: Sendable {
    let folder: URL
    let version: URL
    private let home = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)

    init() throws {
        let disk = FileManager.default
        folder = home.appending(path: "video", directoryHint: .isDirectory)
        version = folder.appending(path: "versions/1", directoryHint: .isDirectory)
        for name in ["files", "media", "versions"] {
            try disk.createDirectory(at: folder.appending(path: name), withIntermediateDirectories: true)
        }
        try VersionFolder.make(version)
        let scenes = Bundle.module.url(forResource: "Scenes", withExtension: nil)!
        for name in try disk.contentsOfDirectory(atPath: scenes.path) {
            try disk.copyItem(at: scenes.appending(path: name), to: version.appending(path: name))
        }
    }

    deinit {
        try? FileManager.default.removeItem(at: home)
    }

    /// Makes `files/clip.mp4`, which shows the number of each of its frames.
    func makeClip(frames: Int, fps: Int32, width: Int = 540, height: Int = 960) async throws {
        let block = width / 10
        let writer = try AVAssetWriter(outputURL: folder.appending(path: "files/clip.mp4"), fileType: .mp4)
        let format = CVPixelBufferCreationAttributes(
            pixelFormatType: CVPixelFormatType(rawValue: kCVPixelFormatType_32BGRA),
            size: CVImageSize(width: width, height: height))
        let input = writer.inputPixelBufferReceiver(
            for: AVAssetWriterInput(
                mediaType: .video,
                outputSettings: [
                    AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
                ]),
            pixelBufferAttributes: format)
        try writer.start()
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<frames {
            let picture = try CVMutablePixelBuffer(format)
            picture.withUnsafeBuffer { buffer in
                CVPixelBufferLockBaseAddress(buffer, [])
                let context = CGContext(
                    data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height, bitsPerComponent: 8,
                    bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
                context.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.5, alpha: 1))
                context.fill(CGRect(x: 0, y: 0, width: width, height: height))
                for index in 0..<10 {
                    context.setFillColor(frame >> index & 1 == 1 ? .white : .black)
                    context.fill(CGRect(x: index * block, y: 0, width: block, height: block))
                }
                CVPixelBufferUnlockBaseAddress(buffer, [])
            }
            try await input.append(
                CVReadOnlyPixelBuffer(picture), with: CMTime(value: CMTimeValue(frame), timescale: fps))
        }
        input.finish()
        await writer.finishWriting()
        if let error = writer.error { throw error }
    }
}

extension TestVideo {
    /// Makes `files/<name>.wav`, or an AAC file `files/<name>.m4a`, with one channel. The rate is the number of samples a
    /// second.
    func makeSound(_ name: String, _ samples: [Float], rate: Int = 48000, isAAC: Bool = false) throws {
        var settings: [String: Any] = [AVSampleRateKey: rate, AVNumberOfChannelsKey: 1]
        settings[AVFormatIDKey] = isAAC ? kAudioFormatMPEG4AAC : kAudioFormatLinearPCM
        if !isAAC { settings[AVLinearPCMBitDepthKey] = 16 }
        let file = try AVAudioFile(
            forWriting: folder.appending(path: "files/\(name).\(isAAC ? "m4a" : "wav")"), settings: settings)
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(samples.count))!
        buffer.frameLength = buffer.frameCapacity
        for (index, sample) in samples.enumerated() { buffer.floatChannelData![0][index] = sample }
        try file.write(from: buffer)
    }
}

/// The left channel of all sounds together, 48,000 samples a second.
func samples(of asset: AVAsset, _ mix: AVAudioMix? = nil) async throws -> [Float] {
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderAudioMixOutput(
        audioTracks: try await asset.loadTracks(withMediaType: .audio),
        audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false,
        ])
    output.audioMix = mix
    let provider = reader.outputProvider(for: output)
    try reader.start()
    var samples: [Float] = []
    while let buffer = try await provider.next() {
        try buffer.withUnsafeSampleBuffer { buffer in
            let bytes = try buffer.dataBuffer!.dataBytes()
            samples += bytes.withUnsafeBytes { bytes in
                let both = bytes.bindMemory(to: Float.self)
                return stride(from: 0, to: both.count, by: 2).map { both[$0] }
            }
        }
    }
    return samples
}

/// The number that the ten blocks along the bottom of a picture show, see `Scenes/blocks.css`.
func frameNumber(in picture: CGImage) -> Int {
    let context = CGContext(
        data: nil, width: 10, height: 1, bitsPerComponent: 8, bytesPerRow: 10, space: CGColorSpaceCreateDeviceGray(),
        bitmapInfo: CGImageAlphaInfo.none.rawValue)!
    // Each pixel gets the middle of a block.
    context.interpolationQuality = .none
    let height = CGFloat(picture.height * 10) / CGFloat(picture.width)
    context.draw(picture, in: CGRect(x: 0, y: 0, width: 10, height: height))
    let blocks = context.data!.assumingMemoryBound(to: UInt8.self)
    return (0..<10).reduce(0) { $0 | (blocks[$1] > 128 ? 1 << $1 : 0) }
}
