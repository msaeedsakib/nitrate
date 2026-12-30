import Foundation

/// Keeps the ID of the user's Google API client in the preferences and its secret in the Keychain.
struct ClientStore: Sendable {
    private nonisolated(unsafe) let preferences: UserDefaults
    private let keychain: Keychain
    private static let id = "googleClientID"
    private static let secret = "google-client-secret"

    init(_ places: Places) {
        preferences = places.preferences
        keychain = places.keychain
    }

    func read() throws -> GoogleClient? {
        guard let id = preferences.string(forKey: Self.id), let secret = try keychain.read(Self.secret) else { return nil }
        return GoogleClient(id: id, secret: secret)
    }

    func write(_ client: GoogleClient) throws {
        try keychain.write(Self.secret, client.secret)
        preferences.set(client.id, forKey: Self.id)
    }

    func remove() throws {
        try keychain.remove(Self.secret)
        preferences.removeObject(forKey: Self.id)
    }
}
