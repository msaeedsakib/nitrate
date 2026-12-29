import AVFoundation

/// Every sound of a video at its time and with its volume. The composition lasts as long as the video and is silent where
/// nothing plays.
struct SoundMix {
    let composition = AVMutableComposition()
    let mix = AVMutableAudioMix()
    /// How long the sounds and the sounds of the clips are, by the path in `file` or `clip`.
    let lengths: [String: Double]
    /// The composition cannot be read without the files it was made of.
    private let assets: [AVURLAsset]

    struct Unreadable: LocalizedError {
        let errorDescription: String?
    }

    private struct Track {
        let track: AVAssetTrack
        let range: CMTimeRange
        let silence: Silence
    }

    private struct Source {
        let asset: AVURLAsset
        let tracks: [Track]
        /// When its sound ends.
        let length: Double
    }

    /// The folder is that of a version.
    static func make(_ contents: Contents, folder: URL) async throws -> SoundMix {
        var contents = contents
        contents.giveIDs()
        let clips = contents.scenes.compactMap(\.clip) + contents.top.filter { $0.type == .clip }.compactMap(\.file)
        var sources: [String: Source] = [:]
        for path in Set(contents.sounds.map(\.file) + clips) { sources[path] = try await source(path, in: folder) }
        return try SoundMix(contents, sources, silence: await Silence(rate: 48000))
    }

    private init(_ contents: Contents, _ sources: [String: Source], silence: Silence) throws {
        assets = sources.values.flatMap { [$0.asset] + $0.tracks.map(\.silence.asset) } + [silence.asset]
        lengths = sources.mapValues(\.length)
        let times = Times(contents, lengths: lengths)

        try silence.fill(newTrack(), until: CMTime(times.length))
        for placed in times.sounds {
            guard let sound = contents.sounds.first(where: { $0.id == placed.id }) else { continue }
            try add(sources[sound.file], placed, volume: sound.volume, length: times.length)
        }
        for placed in times.scenes {
            guard let scene = contents.scenes.first(where: { $0.id == placed.id }), let clip = scene.clip else { continue }
            try add(sources[clip], placed, volume: scene.volume, length: times.length)
        }
        for placed in times.top {
            guard let thing = contents.top.first(where: { $0.id == placed.id }), thing.type == .clip, let file = thing.file
            else { continue }
            try add(sources[file], placed, volume: thing.volume, length: times.length)
        }
    }

    private func add(_ source: Source?, _ placed: Placed, volume: Double, length: Double) throws {
        let (start, skip) = (CMTime(placed.start), CMTime(placed.skip))
        for sound in source?.tracks ?? [] {
            let part = CMTimeRange(start: skip, duration: CMTime(placed.end) - start).intersection(sound.range)
            guard part.duration > .zero else { continue }
            let track = try newTrack()
            let at = start + part.start - skip
            try sound.silence.fill(track, until: at)
            try track.insertTimeRange(part, of: sound.track, at: at)

            let volumes = AVMutableAudioMixInputParameters(track: track)
            volumes.setVolume(Float(volume), at: .zero)
            if placed.fades {
                let fade = CMTimeRange(start: CMTime(max(0, length - 0.5)), end: CMTime(length))
                volumes.setVolumeRamp(fromStartVolume: Float(volume), toEndVolume: 0, timeRange: fade)
            }
            mix.inputParameters.append(volumes)
        }
    }

    private func newTrack() throws -> AVMutableCompositionTrack {
        guard let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw AVError(.unknown) }
        return track
    }

    private static func source(_ path: String, in folder: URL) async throws -> Source {
        guard let file = VersionFolder.file(path, in: folder) else {
            throw Unreadable(errorDescription: "\(path) is outside the video's folder.")
        }
        do { return try await source(file) } catch {
            try Task.checkCancellation()
            throw Unreadable(errorDescription: "\(path) could not be opened. \(error.localizedDescription)")
        }
    }

    /// A file can hold sounds that are switched off, such as the spatial one next to the normal one in clips of an iPhone.
    private static func source(_ file: URL) async throws -> Source {
        let asset = AVURLAsset(url: file, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        var tracks: [Track] = []
        for track in try await asset.loadTracks(withMediaType: .audio) {
            let (range, isEnabled, formats) = try await track.load(.timeRange, .isEnabled, .formatDescriptions)
            guard isEnabled, let rate = formats.first?.audioStreamBasicDescription?.mSampleRate else { continue }
            tracks.append(Track(track: track, range: range, silence: try await Silence(rate: rate)))
        }
        let end = if let last = tracks.map(\.range.end).max() { last } else { try await asset.load(.duration) }
        return Source(asset: asset, tracks: tracks, length: end.seconds)
    }
}

/// Fills the time before a sound. When a track is empty there, AVFoundation places a sound that has not 48,000 samples a
/// second too early or too late, by more than a tenth of a second after 100 seconds. With silence of the same rate it is
/// exact.
private struct Silence {
    let asset: AVURLAsset
    private let track: AVAssetTrack
    private static let length = CMTime(10)

    init(rate: Double) async throws {
        asset = AVURLAsset(url: try Self.file(rate: rate))
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw AVError(.unknown) }
        self.track = track
    }

    func fill(_ empty: AVMutableCompositionTrack, until end: CMTime) throws {
        var at = CMTime.zero
        while at < end {
            let part = CMTimeRange(start: .zero, duration: min(Self.length, end - at))
            try empty.insertTimeRange(part, of: track, at: at)
            at = at + part.duration
        }
    }

    /// Made once for each rate.
    private static func file(rate: Double) throws -> URL {
        let folder = URL.temporaryDirectory.appending(path: "Nitrate silence", directoryHint: .isDirectory)
        let file = folder.appending(path: "\(rate).wav")
        let disk = FileManager.default
        if disk.fileExists(atPath: file.path) { return file }

        try disk.createDirectory(at: folder, withIntermediateDirectories: true)
        let new = folder.appending(path: "\(UUID().uuidString).wav")
        let sound = try AVAudioFile(
            forWriting: new,
            settings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16,
            ])
        let count = AVAudioFrameCount(length.seconds * rate)
        guard let samples = AVAudioPCMBuffer(pcmFormat: sound.processingFormat, frameCapacity: count) else {
            throw AVError(.unknown)
        }
        samples.frameLength = count
        try sound.write(from: samples)
        sound.close()
        guard rename(new.path, file.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        return file
    }
}

extension CMTime {
    /// Exact to one of the 48,000 samples of a second.
    fileprivate init(_ seconds: Double) {
        self.init(seconds: seconds, preferredTimescale: 48000)
    }
}
