import SwiftUI
import UserNotifications

/// SwiftUI brings the menus. The windows are the app's own, `AppWindow`, since a hidden debug build cannot keep
/// SwiftUI's windows off the screen and still use them.
@main
struct NitrateApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    init() {
        #if DEBUG
        if Hidden.isOn { Hidden.begin() } else { NSApplication.shared.setActivationPolicy(.regular) }
        #endif
    }

    var body: some Scene {
        Settings { EmptyView() }
            .commands {
                CommandGroup(after: .appInfo) {
                    Button("Check for Updates…") { delegate.checkForUpdates() }
                }
                CommandGroup(replacing: .appSettings) {
                    Button("Settings…") { delegate.showSettings() }.keyboardShortcut(",")
                }
                // macOS adds Close to the File menu, which is there only when it has an item of the app.
                CommandGroup(replacing: .newItem) {
                    Button("New video") { delegate.show(.newVideo(channel: nil)) }.keyboardShortcut("n")
                }
                CommandGroup(replacing: .help) {}
                CommandGroup(before: .sidebar) { EditorCommands(editor: delegate.model.editor) }
                SidebarCommands()
            }
    }
}

/// What the View menu can do with the open video. SwiftUI learns that one was opened only when the menu opens, so the page
/// takes the keys itself.
private struct EditorCommands: View {
    let editor: Editor?

    var body: some View {
        Group {
            Button("Play or Pause") {
                guard let preview = editor?.preview else { return }
                preview.playing ? preview.pause() : preview.play()
            }
            Button("Zoom In") { editor?.zoomIn() }.keyboardShortcut("+")
            Button("Zoom Out") { editor?.zoomOut() }.keyboardShortcut("-")
        }
        .disabled(editor == nil)
        Divider()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, UNUserNotificationCenterDelegate {
    let model = AppModel(places: .current)
    private lazy var window = AppWindow(
        name: "main", size: NSSize(width: 1160, height: 760), content: MainWindow(model: model))
    private lazy var settings = AppWindow(
        name: "settings", size: NSSize(width: 560, height: 560), content: SettingsWindow(model: model))
    private lazy var update: AppWindow = AppWindow(
        name: "update", size: NSSize(width: 480, height: 420),
        content: UpdateWindow(updater: model.updater) { [weak self] in self?.update.performClose(nil) })

    func applicationDidFinishLaunching(_ notification: Notification) {
        if !model.places.hidden { UNUserNotificationCenter.current().delegate = self }
        window.delegate = self
        window.edits = { [model] in model.editor?.session }
        model.showSettings = { [weak self] in self?.showSettings() }
        model.comeToFront = { [weak self] in
            self?.window.makeKeyAndOrderFront(nil)
            // macOS may refuse to make the app active while the user is in the browser, but not to show its window.
            self?.window.orderFrontRegardless()
            NSApp.activate()
        }
        window.makeKeyAndOrderFront(nil)
        model.line.added = Outside.askToNotify
        model.line.ended = { [model] job, outcome in Notices.post(job, outcome: outcome, model: model) }
        model.resume()
        Task { await model.agentServer.start(AgentTools.all(model)) }
        Task { await model.models.load() }
        Task { await model.channels.readAgain() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        window.makeKeyAndOrderFront(nil)
        return true
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender == update { return !model.updater.isInstalling }
        guard model.postedForm?.isChanged == true else { return true }
        Task { if await model.mayLeave() { sender.close() } }
        return false
    }

    func windowWillClose(_ notification: Notification) {
        if notification.object as? NSWindow == update { model.stopUpdate() }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard model.postedForm?.isChanged == true, !model.updater.isInstalling else { return .terminateNow }
        Task { if await model.mayLeave() { sender.terminate(nil) } }
        return .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.editor?.close()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        guard let page = Outside.page(of: response.notification.request.content) else { return }
        await MainActor.run {
            // The video can have been deleted since, or be for "Other", which has no form.
            switch page {
            case .video(let id) where model.library.video(id) == nil, .again(let id) where model.library.video(id) == nil:
                show(.allVideos)
            case .form(let id) where model.library.video(id)?.owner.channel == nil:
                show(model.library.video(id) == nil ? .allVideos : .video(id))
            default: show(page)
            }
            NSApp.activate()
        }
    }

    func show(_ page: Page) {
        model.page = page
        window.makeKeyAndOrderFront(nil)
    }

    func showSettings() {
        settings.makeKeyAndOrderFront(nil)
        Task { await model.models.refresh() }
    }

    func checkForUpdates() {
        update.delegate = self
        update.makeKeyAndOrderFront(nil)
        model.updater.check()
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}
