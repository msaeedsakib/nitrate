import Foundation

/// The user's Google AI Studio key and the model used for each kind of work.
@MainActor @Observable
final class Models {
    enum KeyState: Equatable {
        case works
        /// Google could not be reached when it was entered.
        case unchecked
        /// Google no longer takes it, and why.
        case refused(String)
    }

    let google: GoogleAI
    /// The last characters of the key, all that is ever shown of it.
    private(set) var ending: String?
    private(set) var keyState: KeyState
    /// Why the key could not be read from the Keychain.
    private(set) var keychainProblem: String?
    /// Google's models as they were last read, or nothing when they never were.
    private(set) var list: [String]?
    /// Why the list could not be read the last time.
    private(set) var failure: String?
    private var chosen: [String: String]

    @ObservationIgnored private let address: URL
    @ObservationIgnored private let keychain: Keychain
    @ObservationIgnored private let preferences: UserDefaults
    @ObservationIgnored private var wasRead = false
    @ObservationIgnored private var reading: Task<Void, Never>?

    private nonisolated static let entry = "google-key"

    var hasKey: Bool { ending != nil }

    init(places: Places) {
        let keychain = places.keychain
        self.keychain = keychain
        address = places.google
        preferences = places.preferences
        google = GoogleAI(address: places.google) { try? keychain.read(Self.entry) }
        list = preferences.stringArray(forKey: "googleModels")
        chosen = preferences.dictionary(forKey: "chosenModels") as? [String: String] ?? [:]
        keyState = preferences.bool(forKey: "googleKeyUnchecked") ? .unchecked : .works
        do {
            ending = try keychain.read(Self.entry).map(Self.ending)
        } catch {
            keychainProblem = error.localizedDescription
        }
    }

    // MARK: The key

    /// Checks a key with Google and keeps it, unless Google refuses it. One that could not be checked is kept as such.
    func enter(_ typed: String) async throws {
        let key = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let models = try await GoogleAI(address: address) { key }.models()
            try Task.checkCancellation()
            try keep(key)
            take(models)
        } catch let problem as GoogleProblem where !problem.refused {
            try Task.checkCancellation()
            try keep(key)
            keyState = .unchecked
            preferences.set(true, forKey: "googleKeyUnchecked")
            failure = problem.reason
        }
    }

    func removeKey() throws {
        try keychain.remove(Self.entry)
        ending = nil
        forgetReading()
    }

    private func keep(_ key: String) throws {
        try keychain.write(Self.entry, key)
        ending = Self.ending(of: key)
        keychainProblem = nil
        forgetReading()
    }

    /// What the key from before gave no longer counts.
    private func forgetReading() {
        reading?.cancel()
        reading = nil
        wasRead = false
        failure = nil
    }

    private static func ending(of key: String) -> String { String(key.suffix(min(4, key.count / 2))) }

    // MARK: The list

    /// Reads Google's list when that has not worked since the start.
    func load() async {
        if !wasRead { await refresh() }
    }

    func refresh() async {
        guard hasKey else { return }
        if reading == nil {
            reading = Task {
                await read()
                if !Task.isCancelled { reading = nil }
            }
        }
        await reading?.value
    }

    private func read() async {
        do {
            let models = try await google.models()
            if !Task.isCancelled { take(models) }
        } catch let problem as GoogleProblem where !Task.isCancelled {
            failure = problem.reason
            if problem.refused { keyState = .refused(problem.reason) }
        } catch {}
    }

    private func take(_ models: [String]) {
        list = models
        wasRead = true
        failure = nil
        keyState = .works
        preferences.set(models, forKey: "googleModels")
        preferences.removeObject(forKey: "googleKeyUnchecked")
    }

    // MARK: The models

    /// The one the user chose, or the newest when there is none or it is gone.
    func model(for kind: ModelKind) -> String? {
        let list = list ?? []
        return chosen[kind.rawValue].flatMap { list.contains($0) ? $0 : nil } ?? kind.newest(of: list)
    }

    func choose(_ model: String, for kind: ModelKind) {
        chosen[kind.rawValue] = model
        preferences.set(chosen, forKey: "chosenModels")
    }

    /// The model the user chose when Google no longer lists it.
    func gone(_ kind: ModelKind) -> String? {
        guard let list, let model = chosen[kind.rawValue], !list.contains(model) else { return nil }
        return model
    }

    /// Why what needs a model of this kind is off, or nothing when it is not.
    func why(_ kind: ModelKind) -> String? {
        if !hasKey { return "This needs a Google AI Studio key. You can add one in Settings." }
        if model(for: kind) != nil { return nil }
        if list == nil, let failure { return failure }
        return "No model is selected for \(kind.title.lowercased()). You can choose one in Settings."
    }
}
