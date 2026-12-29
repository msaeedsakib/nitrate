import AVFoundation

/// Sound files the app makes for itself. Each is made once and kept in the temporary folder.
enum SoundFiles {
    static let rate = 48000.0

    /// Ten seconds of nothing.
    static func silence() async throws -> URL {
        try await made("silence.wav") { file in
            let sound = try AVAudioFile(
                forWriting: file,
                settings: [
                    AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
                    AVLinearPCMBitDepthKey: 16,
                ])
            let count = AVAudioFrameCount(rate * 10)
            guard let samples = AVAudioPCMBuffer(pcmFormat: sound.processingFormat, frameCapacity: count) else {
                throw AVError(.unknown)
            }
            samples.frameLength = count
            try sound.write(from: samples)
            sound.close()
        }
    }

    /// A sound with `rate` samples a second. The writer converts and not the reader, which loses the first moment.
    static func converted(_ track: AVAssetTrack, of asset: AVURLAsset, channels: Int) async throws -> URL {
        let file = try FileManager.default.attributesOfItem(atPath: asset.url.resolvingSymlinksInPath().path)
        let number = file[.systemFileNumber] as? Int ?? 0
        let changed = (file[.modificationDate] as? Date ?? .now).timeIntervalSinceReferenceDate
        var format: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
        ]
        let reader = try AVAssetReader(asset: asset)
        let sounds = reader.outputProvider(for: AVAssetReaderTrackOutput(track: track, outputSettings: format))
        format[AVSampleRateKey] = rate
        format[AVNumberOfChannelsKey] = min(channels, 2)
        return try await made("\(number)-\(changed)-\(track.trackID).mov") { [format] file in
            let writer = try AVAssetWriter(outputURL: file, fileType: .mov)
            let input = writer.inputReceiver(for: AVAssetWriterInput(mediaType: .audio, outputSettings: format))
            try reader.start()
            try writer.start()
            writer.startSession(atSourceTime: .zero)
            do {
                while let samples = try await sounds.next() { try await input.append(samples) }
            } catch {
                writer.cancelWriting()
                throw error
            }
            input.finish()
            await writer.finishWriting()
            if let error = writer.error { throw error }
        }
    }

    private static func made(_ name: String, by make: (URL) async throws -> Void) async throws -> URL {
        let folder = URL.temporaryDirectory.appending(path: "Nitrate sounds", directoryHint: .isDirectory)
        let file = folder.appending(path: name)
        let disk = FileManager.default
        if disk.fileExists(atPath: file.path) { return file }

        try disk.createDirectory(at: folder, withIntermediateDirectories: true)
        let new = folder.appending(path: "\(UUID().uuidString).\(file.pathExtension)")
        do { try await make(new) } catch {
            try? disk.removeItem(at: new)
            throw error
        }
        guard rename(new.path, file.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        return file
    }
}
