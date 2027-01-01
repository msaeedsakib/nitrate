import WebKit

/// Holds one view far outside the screens, where nobody sees it. A page without a window does not load footage.
@MainActor
final class OffscreenWindow {
    fileprivate static let place = NSPoint(x: -30000, y: -30000)
    private let window: NSWindow

    struct OnScreen: LocalizedError {
        let errorDescription: String? = "The window for drawing scenes would be on a screen."
    }

    /// The view has the size of the video in points.
    init(_ view: WKWebView) throws {
        window = Window(
            contentRect: NSRect(origin: Self.place, size: view.frame.size), styleMask: .borderless, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.ignoresMouseEvents = true
        window.animationBehavior = .none
        // Mission Control brings every other window onto the screen, wherever it is.
        window.collectionBehavior = .stationary
        window.contentView = view
        window.setFrameOrigin(Self.place)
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
    /// macOS moves every window of the app onto the screen when its main window enters or leaves full screen and when the
    /// screens change. Each such move is asked about here.
    override func constrainFrameRect(_ frame: NSRect, to screen: NSScreen?) -> NSRect {
        NSRect(origin: OffscreenWindow.place, size: frame.size)
    }
}
