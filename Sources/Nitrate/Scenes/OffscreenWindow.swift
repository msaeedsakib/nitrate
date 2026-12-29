import WebKit

/// Holds one view far outside the screens, where nobody sees it. A page without a window does not load footage.
@MainActor
final class OffscreenWindow {
    private let window: NSWindow

    struct OnScreen: LocalizedError {
        let errorDescription: String? = "The window for drawing scenes would be on a screen."
    }

    /// The view has the size of the video in points. It is made smaller, so that one pixel of the video is one of the
    /// screen's, with and without Retina.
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

        let zoom = 1 / window.backingScaleFactor
        window.setContentSize(NSSize(width: view.frame.width * zoom, height: view.frame.height * zoom))
        window.contentView = view
        view.pageZoom = zoom
        window.setFrameOrigin(place)
        if NSScreen.screens.contains(where: { $0.frame.intersects(window.frame) }) { throw OnScreen() }
        window.orderBack(nil)
    }

    func close() {
        window.contentView = nil
        window.close()
    }
}

/// Counts as visible, since WebKit slows a page down and calls no `requestAnimationFrame` in one that is not.
private final class Window: NSWindow {
    override var occlusionState: OcclusionState { .visible }
}
