extension Contents {
    /// Moves a part so that it starts at a time of the video, held between the first and the last frame. One that belongs to a
    /// scene belongs to the scene it starts in then.
    mutating func place(_ part: Selection, at t: Double) {
        guard var thing = self[part] else { return }
        settle(&thing, at: held(Frames.snap(t, fps: fps)), Times(self))
        self[part] = thing
    }

    /// The part stays at its time in the video.
    mutating func belongToVideo(_ part: Selection) {
        guard var thing = self[part], thing.scene != nil else { return }
        let times = Times(self)
        let zero = zero(of: thing.scene, times)
        // What a cut of the scene hides at the start stays hidden.
        if let shown = times.placed(part), shown.start - zero > thing.begins { thing.pullStart(to: shown.start - zero) }
        thing.scene = nil
        thing.move(to: max(0, zero + thing.begins))
        self[part] = thing
    }

    /// The part belongs to the scene it starts in, the later one while two overlap, and stays at its time.
    mutating func belongToScene(_ part: Selection) {
        guard var thing = self[part], thing.scene == nil else { return }
        let times = Times(self)
        let t = thing.begins
        thing.scene = name(ofSceneAt: t, times)
        thing.move(to: t - zero(of: thing.scene, times))
        self[part] = thing
    }

    /// Of a scene also what belongs to it.
    mutating func remove(_ part: Selection) throws {
        switch part {
        case .scene(let id): try removeScene(id)
        case .sound(let id): sounds.removeAll { $0.id == id }
        case .caption(let id): captions.removeAll { $0.id == id }
        case .top(let id): top.removeAll { $0.id == id }
        }
    }

    // MARK: Adding

    /// Adds a caption that shows for 2 seconds.
    mutating func addCaption(_ text: String, at t: Double) -> Selection {
        let t = held(t)
        captions.append(Caption(text: text, from: t, to: t + 2))
        giveIDs()
        let caption = Selection.caption(captions[captions.count - 1].id)
        belongToScene(caption)
        return caption
    }

    /// Adds a sound of the user. One that is longer than what is left of the scene belongs to the whole video.
    mutating func addSound(_ file: String, name: String, length: Double, at t: Double) -> Selection {
        let t = held(t)
        sounds.append(Sound(name: name, file: file, at: t))
        giveIDs()
        let sound = Selection.sound(sounds[sounds.count - 1].id)
        if let scene = Times(self).scene(startingFor: t), t + length < scene.end + Frames.tolerance { belongToScene(sound) }
        return sound
    }

    // MARK: Pulling and cutting

    /// Pulls the start of a part to a time of the video. What is left of it keeps its time, and at least one frame is left.
    mutating func pull(_ part: Selection, start t: Double, lengths: [String: Double]) {
        let t = Frames.snap(t, fps: fps)
        pullStart(part, lengths) { _ in t }
    }

    /// The same for its end. A sound that is pulled to the end of the video plays on after it again.
    mutating func pull(_ part: Selection, end t: Double, lengths: [String: Double]) {
        let last = Times(self).length
        var t = min(Frames.snap(t, fps: fps), last)
        if case .sound = part, t > last - Frames.tolerance { t = .infinity }
        pullEnd(part, lengths) { [t] _ in t }
    }

    /// Sets how much is cut off at the start of a sound or of a clip on top. It starts later by as much.
    mutating func cutStart(of part: Selection, _ cut: Double, lengths: [String: Double]) {
        guard let thing = self[part] else { return }
        let start = thing.earliest + Frames.snap(cut, fps: fps)
        pullStart(part, lengths) { zero in zero + start }
    }

    mutating func cutSound(_ id: String, end cut: Double, lengths: [String: Double]) {
        guard let sound = sounds.first(where: { $0.id == id }), let length = lengths[sound.file] else { return }
        let end = sound.at - sound.cutStart + length - Frames.snap(cut, fps: fps)
        pullEnd(.sound(id), lengths) { zero in zero + end }
    }

    // MARK: Volume and words

    /// Sets how loud a sound or an own clip is.
    mutating func setVolume(_ volume: Double, of part: Selection) {
        let volume = min(max(0, volume), 2)
        if case .sound(let id) = part, let index = sounds.firstIndex(where: { $0.id == id }) {
            sounds[index].volume = volume
        } else if case .scene(let id) = part, let index = scenes.firstIndex(where: { $0.id == id }) {
            scenes[index].volume = volume
        } else if case .top(let id) = part, let index = top.firstIndex(where: { $0.id == id }) {
            top[index].volume = volume
        }
    }

    /// The words of a caption or of an own text.
    func words(of part: Selection) -> String? {
        switch part {
        case .caption(let id): captions.first { $0.id == id }?.text
        case .top(let id): top.first { $0.id == id }?.text
        case .scene, .sound: nil
        }
    }

    mutating func setWords(_ words: String, of part: Selection) {
        if case .caption(let id) = part, let index = captions.firstIndex(where: { $0.id == id }) {
            captions[index].text = words
        } else if case .top(let id) = part, let index = top.firstIndex(where: { $0.id == id }) {
            top[index].text = words
        }
    }

    // MARK: Times

    /// When a part plays, in seconds from the start of the video. While cuts leave nothing of it, when it would play.
    func span(of part: Selection, _ times: Times) -> (start: Double, end: Double) {
        if let placed = times.placed(part) { return (placed.start, placed.end) }
        guard let thing = self[part] else { return (0, 0) }
        let zero = zero(of: thing.scene, times)
        return (zero + thing.begins, zero + thing.ends)
    }

    /// A time of the video, not before its first frame and not after its last.
    func held(_ t: Double) -> Double {
        min(max(0, t), Frames.last(Times(self).length, fps: fps)).clean
    }

    /// When a scene would start in the video if it were not cut, or 0 without one.
    private func zero(of scene: String?, _ times: Times) -> Double {
        guard let id = scenes.first(where: { $0.name == scene })?.id, let placed = times.scenes.first(where: { $0.id == id })
        else { return 0 }
        return placed.start - placed.skip
    }

    /// The scene at the first whole frame from a time on. An agent's times can lie between two frames, and a scene that ends
    /// before the next one would leave nothing to see of what starts there.
    private func name(ofSceneAt t: Double, _ times: Times) -> String? {
        let frame = ((t - Frames.tolerance) * Double(fps)).rounded(.up) / Double(fps)
        let scene = times.scene(startingFor: held(frame))
        return scenes.first { $0.id == scene?.id }?.name
    }

    private func settle(_ thing: inout any Timed, at t: Double, _ times: Times) {
        if thing.scene != nil { thing.scene = name(ofSceneAt: t, times) }
        thing.move(to: t - zero(of: thing.scene, times))
    }

    /// The closure gets when the scene of the part would start, and gives the new start in the video.
    private mutating func pullStart(_ part: Selection, _ lengths: [String: Double], to time: (Double) -> Double) {
        guard var thing = self[part] else { return }
        let times = Times(self, lengths: lengths)
        let zero = zero(of: thing.scene, times)
        let frame = 1 / Double(fps)
        let latest = ((span(of: part, times).end - frame + Frames.tolerance) * Double(fps)).rounded(.down) / Double(fps)
        let t = max(0, zero + thing.earliest, min(time(zero), latest))
        thing.pullStart(to: t - zero)
        settle(&thing, at: t, times)
        self[part] = thing
    }

    private mutating func pullEnd(_ part: Selection, _ lengths: [String: Double], to time: (Double) -> Double) {
        guard var thing = self[part] else { return }
        let times = Times(self, lengths: lengths)
        let zero = zero(of: thing.scene, times)
        let earliest = span(of: part, times).start + 1 / Double(fps)
        thing.pullEnd(to: max(earliest, time(zero)) - zero, length: thing.source.flatMap { lengths[$0] })
        self[part] = thing
    }

    private subscript(part: Selection) -> (any Timed)? {
        get {
            switch part {
            case .scene: nil
            case .sound(let id): sounds.first { $0.id == id }
            case .caption(let id): captions.first { $0.id == id }
            case .top(let id): top.first { $0.id == id }
            }
        }
        set {
            func put<Item: Part>(_ item: Item, in list: inout [Item]) {
                if let index = list.firstIndex(where: { $0.id == item.id }) { list[index] = item }
            }
            switch newValue {
            case let sound as Sound: put(sound, in: &sounds)
            case let caption as Caption: put(caption, in: &captions)
            case let thing as Top: put(thing, in: &top)
            default: break
            }
        }
    }
}

extension Times {
    fileprivate func placed(_ part: Selection) -> Placed? {
        switch part {
        case .scene(let id): scenes.first { $0.id == id }
        case .sound(let id): sounds.first { $0.id == id }
        case .caption(let id): captions.first { $0.id == id }
        case .top(let id): top.first { $0.id == id }
        }
    }
}

/// What stands in the timeline beside the scenes. Its times count from the uncut start of its scene, or from the start of the
/// video when it has none.
private protocol Timed: Part {
    var scene: String? { get set }
    var begins: Double { get }
    var ends: Double { get }
    /// How far its start can be pulled out.
    var earliest: Double { get }
    /// The file whose length says how far its end can be pulled out.
    var source: String? { get }

    /// Keeps how long it is.
    mutating func move(to time: Double)
    mutating func pullStart(to time: Double)
    mutating func pullEnd(to time: Double, length: Double?)
}

extension Sound: Timed {
    fileprivate var begins: Double { at }
    /// Not known without its file.
    fileprivate var ends: Double { .infinity }
    fileprivate var earliest: Double { at - cutStart }
    fileprivate var source: String? { file }

    fileprivate mutating func move(to time: Double) { at = max(0, time.clean) }

    fileprivate mutating func pullStart(to time: Double) {
        cutStart = max(0, (cutStart + time - at).clean)
        at = time
    }

    fileprivate mutating func pullEnd(to time: Double, length: Double?) {
        if let length { cutEnd = max(0, (at - cutStart + length - time).clean) }
    }
}

extension Caption: Timed {
    fileprivate var begins: Double { from }
    fileprivate var ends: Double { to }
    fileprivate var earliest: Double { -.infinity }
    fileprivate var source: String? { nil }

    fileprivate mutating func move(to time: Double) { (from, to) = (time.clean, (to + time - from).clean) }
    fileprivate mutating func pullStart(to time: Double) { from = time.clean }
    fileprivate mutating func pullEnd(to time: Double, length: Double?) { to = time.clean }
}

extension Top: Timed {
    fileprivate var begins: Double { from }
    fileprivate var ends: Double { to }
    fileprivate var earliest: Double { type == .clip ? from - cutStart : -.infinity }
    fileprivate var source: String? { type == .clip ? file : nil }

    fileprivate mutating func move(to time: Double) { (from, to) = (time.clean, (to + time - from).clean) }

    fileprivate mutating func pullStart(to time: Double) {
        if type == .clip { cutStart = max(0, (cutStart + time - from).clean) }
        from = time.clean
    }

    fileprivate mutating func pullEnd(to time: Double, length: Double?) {
        to = min(time, from - cutStart + (length ?? .infinity)).clean
    }
}

extension Double {
    /// Without what adding and taking away leaves behind the ninth digit.
    fileprivate var clean: Double { (self * 1e9).rounded() / 1e9 }
}
