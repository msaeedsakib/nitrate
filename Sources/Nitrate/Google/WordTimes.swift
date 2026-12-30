import AVFoundation

/// A spoken word, with its times in seconds from the start of the sound.
struct Word: Encodable, Equatable {
    let text: String
    var start: Double
    var end: Double
}

/// When each word of a sound is spoken.
enum WordTimes {
    private static let rate = 24000
    @MainActor private static var reading: Task<Data, any Error>?

    /// The words of a sound file or of a clip with sound. The model is one for word times.
    @MainActor
    static func of(_ file: URL, with model: String, by google: GoogleAI) async throws -> [Word] {
        // One after the other: AVFoundation holds a thread while it reads, and many at once would stop the whole app.
        let before = reading
        let task = Task {
            _ = await before?.result
            return try await samples(of: file)
        }
        reading = task
        defer { if reading == task { reading = nil } }
        let samples = try await task.value
        let sound = MediaRequest.Input(type: "audio", mimeType: "audio/wav", data: .wav(samples, rate: rate, channels: 1))
        return await correct(try await google.words(in: sound, with: model), samples: samples)
    }

    @concurrent
    private static func correct(_ words: [Word], samples: Data) async -> [Word] {
        let sound = samples.withUnsafeBytes { $0.bindMemory(to: Int16.self).map(Float.init) }
        return correct(words, sound: sound, rate: Double(rate))
    }

    /// Google places a word that follows a pause up to half a second too early. Such a word starts where the sound begins
    /// again.
    static func correct(_ words: [Word], sound: [Float], rate: Double) -> [Word] {
        let pauses = pauses(in: sound, rate: rate)
        return words.map { word in
            var word = word
            let pause = pauses.first {
                word.start < $0.upperBound && word.start >= min($0.lowerBound, $0.upperBound - 0.5) && word.end > $0.upperBound
            }
            if let pause { word.start = pause.upperBound }
            word.end = max(word.start, word.end)
            return word
        }
    }

    /// Where the sound is quieter than 1% of its loudest sample for at least 0.15 seconds and begins again after that, in
    /// seconds, to the millisecond.
    private static func pauses(in sound: [Float], rate: Double) -> [Range<Double>] {
        func seconds(_ index: Int) -> Double { (Double(index) / rate * 1000).rounded() / 1000 }
        let quiet = sound.reduce(0) { max($0, abs($1)) } / 100
        var pauses: [Range<Double>] = []
        var start = 0
        for (index, sample) in sound.enumerated() where abs(sample) >= quiet {
            if Double(index - start) >= 0.15 * rate { pauses.append(seconds(start)..<seconds(index)) }
            start = index + 1
        }
        return pauses
    }

    /// All sounds of a file as one, with 16 bits a sample and as the app plays them.
    @concurrent
    private static func samples(of file: URL) async throws -> Data {
        let asset = AVURLAsset(url: file, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        var tracks: [AVAssetTrack] = []
        for track in (try? await asset.loadTracks(withMediaType: .audio)) ?? [] where try await track.load(.isEnabled) {
            tracks.append(track)
        }
        guard !tracks.isEmpty else { throw ToolProblem(message: "\(file.path) has no sound that macOS can read.") }
        let longest = MediaRequest.Input.largest / (rate * 2)
        guard try await asset.load(.duration).seconds <= Double(longest) else {
            throw ToolProblem(message: "\(file.path) is longer than \(longest / 60) minutes, which is more than Google takes.")
        }

        let reader = try AVAssetReader(asset: asset)
        let sounds = reader.outputProvider(
            for: AVAssetReaderAudioMixOutput(
                audioTracks: tracks,
                audioSettings: [
                    AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
                    AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
                    AVLinearPCMIsNonInterleaved: false,
                ]))
        try reader.start()
        var samples = Data()
        while let part = try await sounds.next() {
            try part.withUnsafeSampleBuffer { part in
                // The sound of a clip can begin after its picture.
                if samples.isEmpty {
                    samples = Data(count: Int(part.presentationTimeStamp.seconds * Double(rate)) * 2)
                }
                if let bytes = try part.dataBuffer?.dataBytes() { samples += bytes }
            }
        }
        return samples
    }
}
