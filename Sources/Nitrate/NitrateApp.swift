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
                CommandGroup(replacing: .appSettings) {}
                // macOS adds Close to the File menu, which is there only when it has an item of the app.
                CommandGroup(replacing: .newItem) {
                    Button("New video") { delegate.show(.newVideo(channel: nil)) }.keyboardShortcut("n")
                }
                CommandGroup(replacing: .help) {}
                SidebarCommands()
            }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    let model = AppModel(places: .current)
    private lazy var window = AppWindow(
        name: "main", size: NSSize(width: 1160, height: 760), content: MainWindow(model: model))

    func applicationDidFinishLaunching(_ notification: Notification) {
        if !model.places.hidden { UNUserNotificationCenter.current().delegate = self }
        window.makeKeyAndOrderFront(nil)
        Task { await model.agentServer.start(AgentTools.all(model)) }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        window.makeKeyAndOrderFront(nil)
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        guard let page = Outside.page(of: response.notification.request.content) else { return }
        await MainActor.run {
            show(page)
            NSApp.activate()
        }
    }

    func show(_ page: Page) {
        model.page = page
        window.makeKeyAndOrderFront(nil)
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}
