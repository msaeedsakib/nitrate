import Foundation

/// A version number such as 0.1.0, also with the "v" that a release's tag has before it.
struct Version: Comparable, CustomStringConvertible, Sendable {
    private let major: Int
    private let minor: Int
    private let patch: Int

    init?(_ text: String) {
        guard let parts = text.wholeMatch(of: /v?(\d+)\.(\d+)\.(\d+)/)?.output, let major = Int(parts.1),
            let minor = Int(parts.2), let patch = Int(parts.3)
        else { return nil }
        (self.major, self.minor, self.patch) = (major, minor, patch)
    }

    /// The version of the app in a folder, or nothing when it is no app.
    init?(of app: URL) {
        let facts = NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist"))
        guard let text = facts?["CFBundleShortVersionString"] as? String else { return nil }
        self.init(text)
    }

    var description: String { "\(major).\(minor).\(patch)" }

    static func < (one: Version, other: Version) -> Bool {
        (one.major, one.minor, one.patch) < (other.major, other.minor, other.patch)
    }
}
