import AVFoundation

/// Makes the video file of a version.
@MainActor
enum VideoFile {
    /// Gives back the place the file got. A file that is there already is replaced, or with `keepsExisting` stays, and the new
    /// one gets a number. Until the file is complete it has a hidden name made from `id`, in the same folder.
    static func make(
        folder: URL, to file: URL, id: UUID = UUID(), keepsExisting: Bool = false,
        progress: @escaping @MainActor (Double) -> Void
    ) async throws -> URL {
        let contents = try Contents.read(folder)
        let sound = try await SoundMix.make(contents, folder: folder)
        let hidden = temporary(id, beside: file)
        removeTemporary(id, beside: file)
        let target = file.deletingLastPathComponent()
        // Finds the folder also when it was moved meanwhile, and the half file with it.
        let bookmark = try? target.bookmarkData()
        do {
            try await write(contents, sound, folder: folder, to: hidden, progress: progress)
            try Task.checkCancellation()
            return try place(hidden, at: file, keepsExisting: keepsExisting)
        } catch {
            removeTemporary(id, beside: file)
            guard FileManager.default.fileExists(atPath: target.path) else {
                var isStale = false
                if let bookmark,
                    let moved = try? URL(
                        resolvingBookmarkData: bookmark, options: .withoutMounting, bookmarkDataIsStale: &isStale)
                {
                    removeTemporary(id, beside: moved.appending(path: file.lastPathComponent))
                }
                // With the variant macOS says "The folder", not "The file".
                throw CocoaError(
                    .fileNoSuchFile, userInfo: [NSFilePathErrorKey: target.path, "NSUserStringVariant": "Folder"])
            }
            throw error
        }
    }

    /// Takes away what a file that was never completed left behind.
    static func removeTemporary(_ id: UUID, beside file: URL) {
        try? FileManager.default.removeItem(at: temporary(id, beside: file))
    }

    private static func temporary(_ id: UUID, beside file: URL) -> URL {
        file.deletingLastPathComponent().appending(path: ".\(id.uuidString).mp4")
    }

    private static func place(_ made: URL, at file: URL, keepsExisting: Bool) throws -> URL {
        if keepsExisting { return try file.withFreeName { try FileManager.default.moveItem(at: made, to: $0) } }
        guard rename(made.path, file.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        return file
    }

    // MARK: Picture and sound

    private static func write(
        _ contents: Contents, _ sound: SoundMix, folder: URL, to file: URL, progress: @MainActor (Double) -> Void
    ) async throws {
        let frames = Frames.count(Times(contents).length, fps: contents.fps)
        let end = CMTime(value: CMTimeValue(frames), timescale: CMTimeScale(contents.fps))

        let writer = try AVAssetWriter(outputURL: file, fileType: .mp4)
        let pictures = writer.inputPixelBufferReceiver(
            for: AVAssetWriterInput(mediaType: .video, outputSettings: pictureSettings(contents)),
            pixelBufferAttributes: nil)
        let sounds = writer.inputReceiver(for: AVAssetWriterInput(mediaType: .audio, outputSettings: soundSettings))

        let reader = try AVAssetReader(asset: sound.composition)
        let output = AVAssetReaderAudioMixOutput(
            audioTracks: sound.composition.tracks(withMediaType: .audio), audioSettings: mixSettings)
        output.audioMix = sound.mix
        let mixed = reader.outputProvider(for: output)

        try reader.start()
        try writer.start()
        writer.startSession(atSourceTime: .zero)
        async let heard: Void = copy(mixed, to: sounds)
        do {
            try await draw(contents, folder: folder, frames: frames, to: pictures, progress: progress)
        } catch {
            // Sound that waits for the writer would wait for ever.
            writer.cancelWriting()
            throw error
        }
        try await heard
        writer.endSession(atSourceTime: end)
        await writer.finishWriting()
        if let error = writer.error { throw error }
    }

    private static func draw(
        _ contents: Contents, folder: URL, frames: Int, to pictures: AVAssetWriterInput.PixelBufferReceiver,
        progress: @MainActor (Double) -> Void
    ) async throws {
        let pool = try CVMutablePixelBuffer.Pool(
            pixelBufferAttributes: CVPixelBufferCreationAttributes(
                pixelFormatType: CVPixelFormatType(rawValue: kCVPixelFormatType_32BGRA),
                size: CVImageSize(width: contents.width, height: contents.height)))
        let stage = Stage(contents: contents, folder: folder)
        defer { stage.close() }
        for frame in 0..<frames {
            try Task.checkCancellation()
            var buffer = try pool.makeMutablePixelBuffer()
            // From these the writer turns the colours into those of BT.709.
            buffer.attachments.colorPrimaries = .itu_R_709_2
            buffer.attachments.transferFunction = .sRGB
            try await stage.draw(at: Double(frame) / Double(contents.fps), into: canvas(on: buffer))
            buffer.withUnsafeBuffer { _ = CVPixelBufferUnlockBaseAddress($0, []) }
            let time = CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(contents.fps))
            try await pictures.append(CVReadOnlyPixelBuffer(buffer), with: time)
            progress(Double(frame + 1) / Double(frames))
        }
        pictures.finish()
    }

    /// It ends the sound also after an error, since the writer takes no more pictures while it waits for sound.
    private nonisolated static func copy(
        _ mixed: AVAssetReaderOutput.Provider<CMReadySampleBuffer<CMSampleBuffer.DynamicContent>>,
        to sounds: AVAssetWriterInput.SampleBufferReceiver
    ) async throws {
        defer { sounds.finish() }
        while let samples = try await mixed.next() { try await sounds.append(samples) }
    }

    // MARK: The format

    private static func pictureSettings(_ contents: Contents) -> [String: Any] {
        [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: contents.width, AVVideoHeightKey: contents.height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
            AVVideoCompressionPropertiesKey: [
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoAverageBitRateKey: contents.fps == 60 ? 24_000_000 : 16_000_000,
                AVVideoExpectedSourceFrameRateKey: contents.fps,
            ],
        ]
    }

    private static let soundSettings: [String: Any] = [
        AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 320_000,
    ]

    private static let mixSettings: [String: Any] = [
        AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2,
        AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false,
    ]

    /// Locks the buffer, which has to be unlocked after drawing.
    private nonisolated static func canvas(on buffer: borrowing CVMutablePixelBuffer) -> CGContext {
        buffer.withUnsafeBuffer { buffer in
            CVPixelBufferLockBaseAddress(buffer, [])
            nonisolated(unsafe) let canvas = CGContext(
                data: CVPixelBufferGetBaseAddress(buffer), width: CVPixelBufferGetWidth(buffer),
                height: CVPixelBufferGetHeight(buffer), bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            return canvas
        }
    }
}
