/// When something plays, in seconds from the start of the video.
struct Placed: Hashable, Sendable {
    let id: String
    let start: Double
    let end: Double
    /// How many seconds of the thing itself lie before `start`.
    let skip: Double
    /// Whether its sound would play on after the end of the video, and so fades out over the last half second.
    let fades: Bool

    /// The frame at `end` is no longer a part of it.
    func plays(at t: Double) -> Bool {
        (start..<end).contains(t + Frames.tolerance)
    }
}

/// When everything in a video plays, after cuts and moves. What does not play at all is left out.
struct Times: Sendable {
    /// How long the video is.
    let length: Double
    let scenes: [Placed]
    let sounds: [Placed]
    let captions: [Placed]
    let top: [Placed]

    /// `lengths` says how long the sounds and the clips on top are, by the path in `file`. One without a length is taken
    /// to last until the end of the video.
    init(_ contents: Contents, lengths: [String: Double] = [:]) {
        var spans: [(scene: SceneItem, start: Double, end: Double)] = []
        for scene in contents.scenes {
            let plays = max(0, scene.length - scene.cutStart - scene.cutEnd)
            let before = spans.last.map { $0.end - $0.start } ?? 0
            let overlap = scene.clip == nil ? min(scene.overlap, plays, before) : 0
            let start = (spans.last?.end ?? 0) - overlap
            spans.append((scene, start, start + plays))
        }
        let length = spans.last?.end ?? 0

        /// `sound` is when its sound would end by itself, counted like `from` and `to`.
        func place(
            _ id: String, in name: String?, from: Double, to: Double, skip: Double = 0, sound: Double? = nil
        ) -> Placed? {
            var (zero, first, last) = (0.0, 0.0, length)
            if let name {
                guard let (scene, start, end) = spans.first(where: { $0.scene.name == name }) else { return nil }
                zero = start - scene.cutStart
                if scene.cutStart > 0 { first = start }
                if scene.cutEnd > 0 { last = end }
            }
            let start = max(zero + from, first)
            let end = min(zero + to, last)
            guard end - start > Frames.tolerance else { return nil }
            let playsOn = sound.map { zero + $0 > length + Frames.tolerance } ?? false
            return Placed(
                id: id, start: start, end: end, skip: skip + start - (zero + from),
                fades: playsOn && end > length - Frames.tolerance)
        }

        self.length = length
        scenes = spans.compactMap { scene, start, end in
            guard end - start > Frames.tolerance else { return nil }
            return Placed(
                id: scene.id, start: start, end: end, skip: scene.cutStart,
                fades: scene.clip != nil && scene.cutEnd > 0 && end > length - Frames.tolerance)
        }
        sounds = contents.sounds.compactMap { sound in
            let end = sound.at + (lengths[sound.file] ?? .infinity) - sound.cutStart - sound.cutEnd
            return place(sound.id, in: sound.scene, from: sound.at, to: end, skip: sound.cutStart, sound: end)
        }
        captions = contents.captions.compactMap { place($0.id, in: $0.scene, from: $0.from, to: $0.to) }
        top = contents.top.compactMap { thing in
            guard thing.type == .clip else { return place(thing.id, in: thing.scene, from: thing.from, to: thing.to) }
            let end = thing.from + (thing.file.flatMap { lengths[$0] } ?? .infinity) - thing.cutStart
            return place(
                thing.id, in: thing.scene, from: thing.from, to: thing.to, skip: thing.cutStart,
                sound: min(end, thing.to))
        }
    }

    /// The scenes that show at a moment, from the bottom up.
    func scenes(at t: Double) -> [Placed] {
        scenes.filter { $0.plays(at: t) }
    }

    /// The scene that something starting at a moment starts in, the later one while two overlap.
    func scene(startingFor t: Double) -> Placed? {
        scenes.last { $0.plays(at: t) }
    }
}
