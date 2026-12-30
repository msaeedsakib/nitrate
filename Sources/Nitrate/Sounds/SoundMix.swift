import AVFoundation

/// Every sound of a video at its time and with its volume. The composition lasts as long as the video and is silent where
/// nothing plays.
struct SoundMix {
    let composition = AVMutableComposition()
    private(set) var mix = AVMutableAudioMix()
    /// How long the sounds and the sounds of the clips are, by the path in `file` or `clip`.
    let lengths: [String: Double]
    /// The composition cannot be read without the files it was made of.
    private let assets: [AVURLAsset]
    private var parts: [(id: String, track: CMPersistentTrackID, fades: Bool)] = []

    struct Unreadable: LocalizedError {
        let errorDescription: String?
    }

    private struct Track {
        let asset: AVURLAsset
        let track: AVAssetTrack
        let range: CMTimeRange
    }

    private struct Source {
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
        let silence = try await source(try await SoundFiles.silence())
        return try SoundMix(contents, sources, silence: silence)
    }

    /// When the sound of a file ends, as in `lengths`.
    static func length(of file: URL) async throws -> Double {
        try await source(file).length
    }

    private init(_ contents: Contents, _ sources: [String: Source], silence: Source) throws {
        assets = (sources.values + [silence]).flatMap { $0.tracks.map(\.asset) }
        lengths = sources.mapValues(\.length)
        let times = Times(contents, lengths: lengths)

        try fill(with: silence, until: CMTime(times.length))
        for placed in times.sounds {
            guard let sound = contents.sounds.first(where: { $0.id == placed.id }) else { continue }
            try add(sources[sound.file], placed)
        }
        for placed in times.scenes {
            guard let scene = contents.scenes.first(where: { $0.id == placed.id }), let clip = scene.clip else { continue }
            try add(sources[clip], placed)
        }
        for placed in times.top {
            guard let thing = contents.top.first(where: { $0.id == placed.id }), thing.type == .clip, let file = thing.file
            else { continue }
            try add(sources[file], placed)
        }
        takeVolumes(of: contents)
    }

    /// Changes how loud everything is and nothing else. The contents are those it was made of, with other volumes.
    mutating func takeVolumes(of contents: Contents) {
        let volumes = contents.volumes
        let length = composition.duration
        mix = AVMutableAudioMix()
        mix.inputParameters = parts.map { part in
            let volume = Float(volumes[part.id] ?? 1)
            let parameters = AVMutableAudioMixInputParameters()
            parameters.trackID = part.track
            parameters.setVolume(volume, at: .zero)
            if part.fades {
                let fade = CMTimeRange(start: max(.zero, length - CMTime(0.5)), end: length)
                parameters.setVolumeRamp(fromStartVolume: volume, toEndVolume: 0, timeRange: fade)
            }
            return parameters
        }
    }

    private func fill(with silence: Source, until end: CMTime) throws {
        let track = try newTrack()
        var at = CMTime.zero
        while let silence = silence.tracks.first, at < end {
            let part = CMTimeRange(start: .zero, duration: min(silence.range.duration, end - at))
            try track.insertTimeRange(part, of: silence.track, at: at)
            at = at + part.duration
        }
    }

    private mutating func add(_ source: Source?, _ placed: Placed) throws {
        let (start, skip) = (CMTime(placed.start), CMTime(placed.skip))
        for sound in source?.tracks ?? [] {
            let part = CMTimeRange(start: skip, duration: CMTime(placed.end) - start).intersection(sound.range)
            guard part.duration > .zero else { continue }
            let track = try newTrack()
            try track.insertTimeRange(part, of: sound.track, at: start + part.start - skip)
            parts.append((placed.id, track.trackID, placed.fades))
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
    ///
    /// Sounds of another rate than 48,000 are converted first. AVFoundation places them too early or too late after an empty
    /// stretch, by more than a tenth of a second after 100 seconds.
    private static func source(_ file: URL) async throws -> Source {
        let asset = AVURLAsset(url: file, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        var tracks: [Track] = []
        for track in try await asset.loadTracks(withMediaType: .audio) {
            let (range, isEnabled, formats) = try await track.load(.timeRange, .isEnabled, .formatDescriptions)
            guard isEnabled, let format = formats.first?.audioStreamBasicDescription else { continue }
            if format.mSampleRate == SoundFiles.rate {
                tracks.append(Track(asset: asset, track: track, range: range))
            } else {
                let converted = try await SoundFiles.converted(track, of: asset, channels: Int(format.mChannelsPerFrame))
                tracks += try await source(converted).tracks
            }
        }
        let end = if let last = tracks.map(\.range.end).max() { last } else { try await asset.load(.duration) }
        return Source(tracks: tracks, length: end.seconds)
    }
}

extension Contents {
    /// How loud everything with a sound is, by its `id`.
    var volumes: [String: Double] {
        let all = sounds.map { ($0.id, $0.volume) } + scenes.map { ($0.id, $0.volume) } + top.map { ($0.id, $0.volume) }
        return Dictionary(all) { $1 }
    }
}

extension CMTime {
    /// Exact to one of the 48,000 samples of a second.
    init(_ seconds: Double) {
        self.init(seconds: seconds, preferredTimescale: 48000)
    }
}
