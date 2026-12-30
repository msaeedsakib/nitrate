import Foundation

/// Where the app keeps its data and which addresses it talks to.
struct Places: Sendable {
    var videos = URL.moviesDirectory.appending(path: "Nitrate", directoryHint: .isDirectory)
    var support = URL.applicationSupportDirectory.appending(path: "Nitrate", directoryHint: .isDirectory)
    /// What can be made again at any time.
    var caches = URL.cachesDirectory.appending(path: "Nitrate", directoryHint: .isDirectory)
    var downloads = URL.downloadsDirectory
    nonisolated(unsafe) var preferences = UserDefaults.standard
    var keychain = Keychain(service: "com.irixsoft.nitrate")
    var port: UInt16 = 47823
    var hidden = false
    var google = URL(string: "https://generativelanguage.googleapis.com")!
    var youtube = URL(string: "https://youtube.googleapis.com")!
    var signIn = URL(string: "https://accounts.google.com/o/oauth2/v2/auth")!
    var token = URL(string: "https://oauth2.googleapis.com/token")!
    var github = URL(string: "https://api.github.com")!

    /// Takes the place of the Mac's Trash.
    var trash: URL?

    #if DEBUG
    static let current = Places(environment: ProcessInfo.processInfo.environment)

    init() {}

    /// Everything inside a folder that takes the place of the home folder.
    init(home: URL) {
        videos = home.appending(path: "Movies/Nitrate", directoryHint: .isDirectory)
        support = home.appending(path: "Library/Application Support/Nitrate", directoryHint: .isDirectory)
        caches = home.appending(path: "Library/Caches/Nitrate", directoryHint: .isDirectory)
        downloads = home.appending(path: "Downloads", directoryHint: .isDirectory)
        // Through a link, such as /var, macOS would write into the user's own preferences.
        try! FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let real = try! home.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath!
        preferences = UserDefaults(suiteName: "\(real)/Library/Preferences/Nitrate")!
        // In a folder called Keychains macOS would give the file another ending.
        keychain = Keychain(service: "com.irixsoft.nitrate", file: home.appending(path: "Nitrate.keychain"))
        trash = home.appending(path: "Trash", directoryHint: .isDirectory)
    }

    private init(environment: [String: String]) {
        if let home = environment["NITRATE_HOME"] {
            self.init(home: URL(filePath: home, directoryHint: .isDirectory))
        } else {
            self.init()
        }
        func address(_ name: String) -> URL? { environment[name].flatMap { URL(string: $0) } }
        port = environment["NITRATE_PORT"].flatMap { UInt16($0) } ?? port
        hidden = environment["NITRATE_HIDDEN"] != nil
        google = address("NITRATE_GOOGLE") ?? google
        youtube = address("NITRATE_YOUTUBE") ?? youtube
        signIn = address("NITRATE_SIGNIN")?.appending(path: "auth") ?? signIn
        token = address("NITRATE_SIGNIN")?.appending(path: "token") ?? token
        github = address("NITRATE_GITHUB") ?? github
    }
    #else
    static let current = Places()
    #endif
}
