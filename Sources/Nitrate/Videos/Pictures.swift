import AppKit

/// What the list shows of a video that is made: a picture from it and its length in seconds.
@MainActor @Observable
final class Pictures {
    func picture(of video: Video) -> NSImage? { nil }

    func length(of video: Video) -> Double? { nil }
}
