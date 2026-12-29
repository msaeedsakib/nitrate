import WebKit

/// Holds one view far outside the screens, where nobody sees it. A page without a window does not load footage.
@MainActor
final class OffscreenWindow {
    private let window: NSWindow

    struct OnScreen: LocalizedError {
        let errorDescription: String? = "The window for drawing scenes would be on a screen."
    }

    /// The view has the size of the video in points.
    init(_ view: WKWebView) throws {
        let place = NSPoint(x: -30000, y: -30000)
        window = Window(
            contentRect: NSRect(origin: place, size: view.frame.size), styleMask: .borderless, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.ignoresMouseEvents = true
        window.animationBehavior = .none
        window.contentView = view
        window.setFrameOrigin(place)
        if NSScreen.screens.contains(where: { $0.frame.intersects(window.frame) }) { throw OnScreen() }
        window.orderBack(nil)
    }

    func close() {
        window.contentView = nil
        window.close()
    }
}

private final class Window: NSWindow {
    /// WebKit slows a page down and calls no `requestAnimationFrame` in a window that is not visible.
    override var occlusionState: OcclusionState { .visible }
    /// One pixel of the video is one point, with and without Retina. A `pageZoom` would do that too, but with it WebKit
    /// draws font sizes in `vw`, `vh` and `cqw` too small.
    override var backingScaleFactor: CGFloat { 1 }
}
