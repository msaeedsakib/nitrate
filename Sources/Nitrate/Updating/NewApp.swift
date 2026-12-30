import Foundation
import Security

/// The steps between a release's zip and the app in it taking the place of this one.
enum NewApp {
    enum Problem: LocalizedError {
        case missing(Version)
        case notDownloaded(String)
        case notUnpacked(String)
        case noApp
        case wrongVersion(Version, instead: Version)
        case foreignSignature
        case notVerified(String)
        case notReplaced(String)
        case notReopened(String)

        var errorDescription: String? {
            switch self {
            case .missing(let version): "GitHub has no download for Nitrate \(version)."
            case .notDownloaded(let reason): "Couldn’t download the update. \(reason)"
            case .notUnpacked(let reason): "Couldn’t unpack the update. \(reason)"
            case .noApp: "The download didn’t contain Nitrate."
            case .wrongVersion(let found, let version): "The download contains Nitrate \(found) instead of \(version)."
            case .foreignSignature: "The update isn’t signed with the same certificate as this copy of Nitrate."
            case .notVerified(let reason): "Couldn’t verify the update’s signature. \(reason)"
            case .notReplaced(let reason): "Couldn’t replace Nitrate in its folder. \(reason)"
            case .notReopened(let reason): "Couldn’t reopen Nitrate. \(reason)"
            }
        }
    }

    /// Whether another app can take the place of this one. macOS runs an app that was downloaded and not moved since from a
    /// place of its own.
    static func canReplace(_ app: URL) -> Bool {
        !app.path.contains("/AppTranslocation/")
            && [app, app.deletingLastPathComponent()].allSatisfy { FileManager.default.isWritableFile(atPath: $0.path) }
    }

    @concurrent static func unpack(_ zip: URL, into folder: URL) async throws -> URL {
        let ditto = Process()
        let errors = Pipe()
        ditto.executableURL = URL(filePath: "/usr/bin/ditto")
        ditto.arguments = ["-xk", zip.path, folder.path]
        ditto.standardError = errors
        do { try ditto.run() } catch { throw Problem.notUnpacked(error.localizedDescription) }
        let reason = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        ditto.waitUntilExit()
        guard ditto.terminationStatus == 0 else {
            // Its last line is why it gave up, those before are about single files.
            throw Problem.notUnpacked(String(reason.split(whereSeparator: \.isNewline).last?.trimmingPrefix("ditto: ") ?? ""))
        }
        return folder.appending(path: "Nitrate.app", directoryHint: .isDirectory)
    }

    /// Checks that an app is the version that was offered, whole, and signed with the same certificate as the old one.
    @concurrent static func check(_ app: URL, is version: Version, signedLike old: URL) async throws {
        guard let found = Version(of: app) else { throw Problem.noApp }
        guard found == version else { throw Problem.wrongVersion(found, instead: version) }
        var (ours, theirs): (SecStaticCode?, SecStaticCode?)
        var requirement: SecRequirement?
        try check(SecStaticCodeCreateWithPath(old as CFURL, [], &ours))
        try check(SecCodeCopyDesignatedRequirement(ours!, [], &requirement))
        try check(SecStaticCodeCreateWithPath(app as CFURL, [], &theirs))
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        try check(SecStaticCodeCheckValidity(theirs!, flags, requirement!))
    }

    private static func check(_ status: OSStatus) throws {
        if status == errSecCSReqFailed { throw Problem.foreignSignature }
        guard status == errSecSuccess else {
            throw Problem.notVerified(SecCopyErrorMessageString(status, nil) as String? ?? "\(status)")
        }
    }

    /// Starts a small command that waits for this app to end and then opens the one that is in its place.
    @MainActor static func openAfterEnd(_ app: URL) throws -> Process {
        #if DEBUG
        // It gets the environment and the standard input of this one, without which a hidden build would be on the screen.
        let open = "\"$2/Contents/MacOS/Nitrate\""
        #else
        let open = "/usr/bin/open -n \"$2\""
        #endif
        let shell = Process()
        shell.executableURL = URL(filePath: "/bin/sh")
        shell.arguments = [
            "-c", "while kill -0 $1 2>/dev/null; do sleep 0.1; done; exec \(open)", "sh", "\(getpid())", app.path,
        ]
        try shell.run()
        #if DEBUG
        if Hidden.isOn { Hidden.say("outside open \(app.path) as \(shell.processIdentifier)") }
        #endif
        return shell
    }
}
