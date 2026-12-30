import Foundation
import StandIn
import Testing

@testable import Nitrate

@MainActor
final class UpdaterTests {
    private let home = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    private let github = StandIn()
    private var keychain: URL { home.appending(path: "signing.keychain") }

    init() throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    deinit {
        github.stop()
        try? FileManager.default.removeItem(at: home)
    }

    @Test func versionsAreComparedAsNumbers() throws {
        let (nine, ten) = try (#require(Version("0.9.1")), #require(Version("0.10.0")))
        #expect(ten > nine)
        #expect(try #require(Version("v0.2.0")) > #require(Version("0.1.0")))
        #expect(try #require(Version("v0.10.0")) == ten)
        #expect(!(ten > ten))
    }

    @Test func onlyAnAppWithTheSameCertificateTakesThePlace() async throws {
        // A keychain file of its own, which macOS neither searches nor asks about.
        try run("/usr/bin/security", "create-keychain", "-p", "test", keychain.path)
        defer { _ = try? run("/usr/bin/security", "delete-keychain", keychain.path) }
        let (ours, foreign) = try (certificate("ours"), certificate("foreign"))
        let app = try app("0.1.0", in: "installed", signedWith: ours)

        #expect(try await update(app, to: "0.2.0", signedWith: foreign).problem?.contains("same certificate") == true)
        #expect(try await update(app, to: "0.2.0", signedWith: "-").problem?.contains("same certificate") == true)
        #expect(Version(of: app) == Version("0.1.0"))
        try run("/usr/bin/codesign", "--verify", "--strict", app.path)

        #expect(try await update(app, to: "0.2.0", signedWith: ours).problem == nil)
        #expect(Version(of: app) == Version("0.2.0"))
    }

    /// Runs an update to its end, without opening anything.
    private func update(_ app: URL, to version: String, signedWith certificate: String) async throws -> Updater {
        let new = try self.app(version, in: UUID().uuidString, signedWith: certificate)
        let zip = home.appending(path: "\(UUID().uuidString).zip")
        try run("/usr/bin/ditto", "-ck", "--keepParent", new.path, zip.path)
        github.behavior.release = try .init(tag: "v\(version)", zip: Data(contentsOf: zip))
        var places = Places(home: home)
        places.github = try await github.start()
        var quits = false
        let updater = Updater(
            places: places, app: app, openAfterEnd: { _ in try Process.run(URL(filePath: "/usr/bin/true"), arguments: []) },
            quit: { quits = true })
        updater.check()
        while updater.state == .checking { try await Task.sleep(for: .milliseconds(5)) }
        updater.update()
        while updater.problem == nil, !quits { try await Task.sleep(for: .milliseconds(5)) }
        return updater
    }

    /// A made-up app that does nothing.
    private func app(_ version: String, in folder: String, signedWith certificate: String) throws -> URL {
        let app = home.appending(path: "\(folder)/Nitrate.app", directoryHint: .isDirectory)
        let programs = app.appending(path: "Contents/MacOS", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: programs, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(filePath: "/usr/bin/true"), to: programs.appending(path: "Nitrate"))
        let facts = [
            "CFBundleIdentifier": "com.irixsoft.nitrate.test", "CFBundleExecutable": "Nitrate",
            "CFBundlePackageType": "APPL", "CFBundleShortVersionString": version,
        ]
        try PropertyListEncoder().encode(facts).write(to: app.appending(path: "Contents/Info.plist"))
        try run("/usr/bin/codesign", "--force", "--sign", certificate, "--keychain", keychain.path, app.path)
        return app
    }

    /// Makes a certificate in the keychain file and gives its fingerprint.
    private func certificate(_ name: String) throws -> String {
        let (settings, key, certificate, both) = (path("\(name).cnf"), path("\(name).key"), path("\(name).pem"), path("\(name).p12"))
        try """
            [req]
            distinguished_name=name
            x509_extensions=use
            prompt=no
            [name]
            CN=\(name)
            [use]
            keyUsage=critical,digitalSignature
            extendedKeyUsage=critical,codeSigning
            basicConstraints=critical,CA:false
            """.write(toFile: settings, atomically: true, encoding: .utf8)
        let openssl = "/usr/bin/openssl"
        try run(
            openssl, "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "2", "-config", settings, "-keyout", key,
            "-out", certificate)
        try run(openssl, "pkcs12", "-export", "-inkey", key, "-in", certificate, "-out", both, "-passout", "pass:test")
        try run("/usr/bin/security", "import", both, "-k", keychain.path, "-P", "test", "-T", "/usr/bin/codesign")
        // Without this macOS would ask for a password when codesign uses the key.
        try run(
            "/usr/bin/security", "set-key-partition-list", "-S", "apple-tool:,apple:", "-s", "-k", "test", keychain.path)
        let answer = try run(openssl, "x509", "-in", certificate, "-noout", "-fingerprint", "-sha1")
        return try #require(answer.split(separator: "=").last).filter(\.isHexDigit)
    }

    private func path(_ name: String) -> String { home.appending(path: name).path }

    @discardableResult
    private func run(_ tool: String, _ arguments: String...) throws -> String {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(filePath: tool)
        process.arguments = arguments
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        try #require(process.terminationStatus == 0, "\(tool): \(text)")
        return text
    }
}
