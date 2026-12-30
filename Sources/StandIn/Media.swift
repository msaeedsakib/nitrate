import AVFoundation
import ImageIO
import UniformTypeIdentifiers

/// What the stand-in gives in place of what a model makes.
extension StandIn {
    /// A picture of one colour with a hole in it, through which a transparent one shows nothing.
    static func picture(ratio: String, transparent: Bool) throws -> Data {
        let sides = ratio.split(separator: ":").compactMap { Int($0) }
        let size = CGRect(x: 0, y: 0, width: 64 * sides[0], height: 64 * sides[1])
        let context = CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 0.95, green: 0.7, blue: 0.2, alpha: 1))
        context.fill(size)
        let hole = size.insetBy(dx: size.width / 4, dy: size.height / 4)
        if transparent {
            context.clear(hole)
        } else {
            context.setFillColor(.white)
            context.fill(hole)
        }
        let data = NSMutableData()
        let type = transparent ? UTType.png : .jpeg
        guard let file = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(file, context.makeImage()!, nil)
        guard CGImageDestinationFinalize(file) else { throw CocoaError(.fileWriteUnknown) }
        return data as Data
    }

    /// A small clip without sound, ten pictures a second, that gets lighter.
    public static func clip(seconds: Int, vertical: Bool = true) async throws -> Data {
        let place = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: place) }
        let (width, height) = vertical ? (180, 320) : (320, 180)
        let writer = try AVAssetWriter(outputURL: place, fileType: .mp4)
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
        let count = seconds * 10
        for frame in 0..<count {
            let picture = try CVMutablePixelBuffer(format)
            picture.withUnsafeBuffer { buffer in
                CVPixelBufferLockBaseAddress(buffer, [])
                memset(
                    CVPixelBufferGetBaseAddress(buffer), Int32(40 + 180 * frame / count),
                    CVPixelBufferGetBytesPerRow(buffer) * height)
                CVPixelBufferUnlockBaseAddress(buffer, [])
            }
            try await input.append(CVReadOnlyPixelBuffer(picture), with: CMTime(value: CMTimeValue(frame), timescale: 10))
        }
        input.finish()
        await writer.finishWriting()
        if let error = writer.error { throw error }
        return try Data(contentsOf: place)
    }

    /// A tone that is equally loud all the time, as a WAV file with two channels and 48,000 samples a second.
    static func sound(seconds: Int) -> Data {
        let second = (0..<48000).flatMap { index in
            let sample = Int16(16000 * sin(Double(index) * 2 * .pi * 440 / 48000)).littleEndian
            return [sample, sample]
        }.withUnsafeBytes { Data($0) }
        func number(_ value: Int, _ size: Int) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0.prefix(size)) } }
        let size = seconds * second.count
        let format = number(1, 2) + number(2, 2) + number(48000, 4) + number(192000, 4) + number(4, 2) + number(16, 2)
        var file = Data("RIFF".utf8) + number(36 + size, 4) + Data("WAVEfmt ".utf8) + number(16, 4) + format
        file += Data("data".utf8) + number(size, 4)
        for _ in 0..<seconds { file += second }
        return file
    }
}
