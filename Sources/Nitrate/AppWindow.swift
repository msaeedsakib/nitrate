import SwiftUI

/// A window of the app with a SwiftUI view in it. It stays around when it is closed, and macOS keeps its place by its name.
/// Undo and Redo in the Edit menu reach it when nothing in it takes them.
final class AppWindow: NSWindow {
    /// The edits they are for while the user is not typing.
    var edits: () -> EditSession? = { nil }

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

    private var isTyping: Bool { (firstResponder as? NSTextView)?.isEditable == true }

    @objc func undo(_ sender: Any?) {
        if isTyping { firstResponder?.undoManager?.undo() } else { edits()?.undo() }
    }

    @objc func redo(_ sender: Any?) {
        if isTyping { firstResponder?.undoManager?.redo() } else { edits()?.redo() }
    }

    override func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard !isTyping else { return super.validateMenuItem(item) }
        switch item.action {
        case #selector(undo(_:)):
            item.title = UndoManager().undoMenuItemTitle
            return edits()?.canUndo == true
        case #selector(redo(_:)):
            item.title = UndoManager().redoMenuItemTitle
            return edits()?.canRedo == true
        default: return super.validateMenuItem(item)
        }
    }
}
