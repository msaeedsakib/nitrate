import Foundation

extension Contents {
    /// How many pixels of a thing on top always stay inside the picture.
    private static let reachable = 40.0

    // MARK: Adding

    /// Adds a thing whose times are those of the video. It lies above the others, and belongs to the scene it starts in.
    mutating func addTop(_ thing: Top) -> Selection {
        top.append(thing)
        giveIDs()
        let added = Selection.top(top[top.count - 1].id)
        belongToScene(added)
        return added
    }

    /// A new clip, in the middle at half the video's width.
    func newClip(_ file: String, length: Double, at t: Double) -> Top {
        newFootage(.clip, file, length: length, at: t)
    }

    /// A new picture, which shows for 3 seconds.
    func newPicture(_ file: String, at t: Double) -> Top {
        newFootage(.picture, file, length: 3, at: t)
    }

    /// A new text, which shows for 3 seconds.
    func newText(_ words: String, at t: Double) -> Top {
        let t = held(t)
        return Top(
            type: .text, text: words, font: Fonts.system, size: 72, color: "#ffffff", x: Double(width) / 2,
            y: Double(height) / 2, from: t, to: t + 3)
    }

    private func newFootage(_ type: Top.Kind, _ file: String, length: Double, at t: Double) -> Top {
        let t = held(t)
        return Top(
            type: type, file: file, x: Double(width) / 2, y: Double(height) / 2, width: Double(width) / 2, from: t,
            to: t + length)
    }

    // MARK: Place and look

    /// Changes how a thing on top looks and where it is. Its centre can leave the picture, but a part of the thing stays
    /// inside. `least` is how wide and high it is at least for every pixel of its `measure`, as its page says.
    mutating func changeTop(_ id: String, least: CGSize = .zero, _ edit: (inout Top) -> Void) {
        guard let index = top.firstIndex(where: { $0.id == id }) else { return }
        let old = top[index]
        var thing = old
        edit(&thing)
        defer { top[index] = thing }
        if (thing.x, thing.y, thing.measure) == (old.x, old.y, old.measure) { return }

        let largest = thing.type == .text ? height : 4 * width
        thing.measure = min(max(8, thing.measure), Double(largest))
        func hold(_ centre: Double, _ least: Double, within side: Int) -> Double {
            let beyond = max(0, least * thing.measure / 2 - Self.reachable)
            return min(max(0 - beyond, centre), Double(side) + beyond)
        }
        thing.x = hold(thing.x, least.width, within: width)
        thing.y = hold(thing.y, least.height, within: height)
    }
}

extension Top {
    /// What makes it larger and smaller: the size of a text's letters, or the width of a clip or picture.
    var measure: Double {
        get { (type == .text ? size : width) ?? 0 }
        set { if type == .text { size = newValue } else { width = newValue } }
    }

    /// The words of a text, or the name of the file.
    var name: String {
        text ?? file.map { URL(filePath: $0).deletingPathExtension().lastPathComponent } ?? ""
    }
}
