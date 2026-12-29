import SwiftUI

/// A window of the app with a SwiftUI view in it. It stays around when it is closed, and macOS keeps its place by its name.
final class AppWindow: NSWindow {
    init(name: String, size: NSSize, content: some View) {
        super.init(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: true)
        let controller = NSHostingController(rootView: content)
        controller.sceneBridgingOptions = .all
        contentViewController = controller
        setContentSize(size)
        isReleasedWhenClosed = false
        center()
        if !Places.current.hidden { setFrameAutosaveName(name) }
    }
}
