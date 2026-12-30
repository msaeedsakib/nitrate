/// Something on the timeline while the mouse drags it or pulls one of its edges. Its new times are on whole frames.
struct TimelineDrag {
    enum Part {
        case start, middle, end
    }

    /// The thing as it was when the drag began.
    let thing: TimelineRow.Thing
    let part: Part
    let fps: Int
    /// The points of a second, the length of the video and the height of all rows when the drag began. The timeline keeps
    /// them until its end, so that what is dragged stays under the mouse.
    let scale: Double
    let length: Double
    let height: Double
    /// How far the mouse has gone, in seconds.
    var distance = 0.0

    /// Only a scene can be dragged beyond the ends of the video, since its place depends on its middle.
    var start: Double {
        if part == .end { return thing.start }
        let start = Frames.snap(thing.start + distance, fps: fps)
        if case .scene = thing.selection { return start }
        return min(max(0, start), Frames.last(length, fps: fps))
    }

    var isMoved: Bool { start != Frames.snap(thing.start, fps: fps) }

    var end: Double {
        switch part {
        case .start: thing.end
        case .middle: start + thing.end - thing.start
        case .end: Frames.snap(thing.end + distance, fps: fps)
        }
    }

    /// The thing at its new times.
    var moved: TimelineRow.Thing {
        var moved = thing
        (moved.start, moved.end) = (start, end)
        return moved
    }

    /// How much is cut off at its start and end now. Only the one that is pulled changes.
    var cuts: (start: Double, end: Double) {
        switch part {
        case .start: (thing.cutStart + start - thing.start, thing.cutEnd)
        case .middle: (thing.cutStart, thing.cutEnd)
        case .end: (thing.cutStart, thing.cutEnd + thing.end - end)
        }
    }
}
