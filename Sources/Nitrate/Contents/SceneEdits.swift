/// Why something in a video cannot be changed.
enum EditProblem: Error {
    case notThere
    case onlyScene
}

extension Contents {
    /// How much of a scene a cut always leaves, in seconds.
    private static let shortestScene = 0.5

    /// Adds an own clip as a scene, whose index is the one it has afterwards. It lasts whole frames, so that what comes after
    /// it stays on them.
    mutating func addClip(_ file: String, name: String, length: Double, at index: Int) -> Selection {
        let names = Set(scenes.map(\.name))
        var free = name
        var number = 2
        while names.contains(free) {
            free = "\(name) \(number)"
            number += 1
        }
        let frames = max(1, ((length + Frames.tolerance) * Double(fps)).rounded(.down))
        scenes.insert(SceneItem(name: free, clip: file, length: frames / Double(fps)), at: index)
        giveIDs()
        return .scene(scenes[index].id)
    }

    /// The index is the one the scene has afterwards.
    mutating func moveScene(_ id: String, to index: Int) throws {
        let scene = scenes.remove(at: try place(ofScene: id))
        scenes.insert(scene, at: min(max(0, index), scenes.count))
    }

    /// Sets how much is cut off at the start and end. The end that is changed stops where the scene would get too short.
    mutating func cutScene(_ id: String, start: Double, end: Double) throws {
        let index = try place(ofScene: id)
        let scene = scenes[index]
        func stop(_ cut: Double, beside other: Double) -> Double {
            let most = scene.length - Self.shortestScene - other + Frames.tolerance
            let lastFrame = (most * Double(fps)).rounded(.down) / Double(fps)
            return max(0, min(Frames.snap(cut, fps: fps), lastFrame))
        }
        if start != scene.cutStart {
            scenes[index].cutStart = stop(start, beside: end == scene.cutEnd ? end : 0)
        }
        if end != scene.cutEnd {
            scenes[index].cutEnd = stop(end, beside: scenes[index].cutStart)
        }
    }

    /// Removes a scene and what belongs to it.
    mutating func removeScene(_ id: String) throws {
        let index = try place(ofScene: id)
        guard scenes.count > 1 else { throw EditProblem.onlyScene }
        let name = scenes.remove(at: index).name
        sounds.removeAll { $0.scene == name }
        captions.removeAll { $0.scene == name }
        top.removeAll { $0.scene == name }
    }

    private func place(ofScene id: String) throws -> Int {
        guard let index = scenes.firstIndex(where: { $0.id == id }) else { throw EditProblem.notThere }
        return index
    }
}
