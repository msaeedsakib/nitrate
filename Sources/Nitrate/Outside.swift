import AppKit
import UniformTypeIdentifiers
import UserNotifications

/// Everything that leaves the app: the browser, the clipboard, Finder, file windows, the Trash and notifications.
@MainActor
enum Outside {
    static func copy(_ text: String) {
        #if DEBUG
        if Hidden.isOn { return Hidden.say("outside copy \(text)") }
        #endif
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    static func open(_ link: URL) {
        #if DEBUG
        if Hidden.isOn { return Hidden.say("outside open \(link.absoluteString)") }
        #endif
        NSWorkspace.shared.open(link)
    }

    static func show(_ file: URL) {
        #if DEBUG
        if Hidden.isOn { return Hidden.say("outside show \(file.path)") }
        #endif
        NSWorkspace.shared.activateFileViewerSelecting([file])
    }

    /// Files of these types, or of any.
    static func chooseFiles(_ types: [UTType] = []) async -> [URL] {
        #if DEBUG
        if Hidden.isOn { return Hidden.answer("chooseFiles") }
        #endif
        let panel = NSOpenPanel()
        panel.allowedContentTypes = types
        panel.allowsMultipleSelection = true
        return await answer(of: panel) == .OK ? panel.urls : []
    }

    static func choosePicture() async -> URL? {
        #if DEBUG
        if Hidden.isOn { return Hidden.answer("choosePicture").first }
        #endif
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        return await answer(of: panel) == .OK ? panel.url : nil
    }

    /// Asks for the place of an MP4 file. The window also asks whether a file that is already there may be replaced.
    static func choosePlace(name: String, folder: URL) async -> URL? {
        #if DEBUG
        if Hidden.isOn { return Hidden.answer("choosePlace \(folder.appending(path: name).path)").first }
        #endif
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.nameFieldStringValue = name
        panel.directoryURL = folder
        return await answer(of: panel) == .OK ? panel.url : nil
    }

    /// Moves an item to the Trash, or to the folder that takes its place, and gives its place there.
    @discardableResult
    static func trash(_ item: URL, to trash: URL? = Places.current.trash) throws -> URL {
        guard let trash else {
            var place: NSURL?
            try FileManager.default.trashItem(at: item, resultingItemURL: &place)
            return place as URL? ?? item
        }
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        var place = trash.appending(path: item.lastPathComponent)
        if FileManager.default.fileExists(atPath: place.path) {
            place = trash.appending(path: "\(item.lastPathComponent) \(UUID().uuidString)")
        }
        try FileManager.default.moveItem(at: item, to: place)
        return place
    }

    /// Has macOS ask the user whether the app may show notifications. It does that only once.
    static func askToNotify() {
        #if DEBUG
        if Hidden.isOn { return Hidden.say("outside askToNotify") }
        #endif
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    /// Shows a notification, when the user allows them. A click on it opens the page.
    static func notify(title: String, text: String, opens page: Page) {
        #if DEBUG
        if Hidden.isOn { return Hidden.say("outside notify \(title) | \(text) | \(page)") }
        #endif
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = text
        content.sound = .default
        content.userInfo = ["page": (try? JSONEncoder().encode(page)) ?? Data()]
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        Task { try? await UNUserNotificationCenter.current().add(request) }
    }

    nonisolated static func page(of content: UNNotificationContent) -> Page? {
        (content.userInfo["page"] as? Data).flatMap { try? JSONDecoder().decode(Page.self, from: $0) }
    }

    private static func answer(of panel: NSSavePanel) async -> NSApplication.ModalResponse {
        guard let window = NSApp.keyWindow else { return await panel.begin() }
        return await panel.beginSheetModal(for: window)
    }
}
