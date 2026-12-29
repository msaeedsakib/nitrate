/// The whole frames of a video.
enum Frames {
    /// Two times closer than this are the same. It is large enough for times that were rounded to milliseconds, and far
    /// below the length of a frame.
    static let tolerance = 0.0005

    /// The time of the nearest whole frame.
    static func snap(_ t: Double, fps: Int) -> Double {
        (t * Double(fps)).rounded() / Double(fps)
    }

    /// How many frames begin within a length.
    static func count(_ length: Double, fps: Int) -> Int {
        Int(exactly: ((length - tolerance) * Double(fps)).rounded(.up)) ?? .max
    }
}
