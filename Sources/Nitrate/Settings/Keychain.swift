import Foundation
import Security

/// The app's secrets in the macOS Keychain, each under its own name.
struct Keychain: Sendable {
    struct Problem: LocalizedError {
        let status: OSStatus

        var errorDescription: String? { SecCopyErrorMessageString(status, nil) as String? }
    }

    private let service: String
    #if DEBUG
    private var file: URL?
    #endif

    init(service: String) {
        self.service = service
    }

    func read(_ name: String) throws -> String? {
        var found: CFTypeRef?
        let query = try existing(name).merging([kSecReturnData: true]) { $1 }
        let status = SecItemCopyMatching(query as CFDictionary, &found)
        if status == errSecItemNotFound { return nil }
        try check(status)
        return (found as? Data).map { String(decoding: $0, as: UTF8.self) }
    }

    func write(_ name: String, _ value: String) throws {
        let secret = [kSecValueData: Data(value.utf8)]
        let status = try SecItemUpdate(existing(name) as CFDictionary, secret as CFDictionary)
        if status == errSecItemNotFound {
            try check(SecItemAdd(new(name).merging(secret) { $1 } as CFDictionary, nil))
        } else {
            try check(status)
        }
    }

    func remove(_ name: String) throws {
        let status = try SecItemDelete(existing(name) as CFDictionary)
        if status != errSecItemNotFound { try check(status) }
    }

    /// The last characters of a secret, all that is ever shown of it.
    static func ending(of secret: String) -> String { String(secret.suffix(min(4, secret.count / 2))) }

    private func check(_ status: OSStatus) throws {
        guard status == errSecSuccess else { throw Problem(status: status) }
    }

    private func entry(_ name: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: name]
    }

    #if DEBUG
    /// Keeps the secrets in a keychain file in place of the login Keychain. macOS never asks the user about it, and every
    /// debug build can read what another one wrote.
    init(service: String, file: URL) {
        self.service = service
        self.file = file
    }

    private func existing(_ name: String) throws -> [CFString: Any] {
        guard let file else { return entry(name) }
        return try entry(name).merging([kSecMatchSearchList: [opened(file)]]) { $1 }
    }

    private func new(_ name: String) throws -> [CFString: Any] {
        guard let file else { return entry(name) }
        return try entry(name).merging([kSecUseKeychain: opened(file), kSecAttrAccess: openToEveryBuild()]) { $1 }
    }

    @diagnose(DeprecatedDeclaration, as: ignored)
    private func opened(_ file: URL) throws -> SecKeychain {
        let password = "throwaway"
        let length = UInt32(password.utf8.count)
        SecKeychainSetUserInteractionAllowed(false)
        var keychain: SecKeychain?
        if FileManager.default.fileExists(atPath: file.path) {
            try check(SecKeychainOpen(file.path, &keychain))
        } else {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try check(SecKeychainCreate(file.path, length, password, false, nil, &keychain))
        }
        try check(SecKeychainUnlock(keychain, length, password, true))
        return keychain!
    }

    @diagnose(DeprecatedDeclaration, as: ignored)
    private func openToEveryBuild() throws -> SecAccess {
        var access: SecAccess?
        try check(SecAccessCreate(service as CFString, nil, &access))
        var rules: CFArray?
        try check(SecAccessCopyACLList(access!, &rules))
        for rule in rules as! [SecACL] {
            try check(SecACLSetContents(rule, nil, service as CFString, []))
        }
        return access!
    }
    #else
    private func existing(_ name: String) throws -> [CFString: Any] { entry(name) }
    private func new(_ name: String) throws -> [CFString: Any] { entry(name) }
    #endif
}
