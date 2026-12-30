import Foundation

/// The user's Google API client and the channels connected with it, in `channels.json` in the app's data. Their pictures
/// are in `channels/` next to it.
@MainActor @Observable
final class Channels {
    /// In the order they were connected, the removed ones too.
    private(set) var list: [Channel] = [] {
        didSet { if list.map(\.status) != oldValue.map(\.status) { statusChanged.forEach { $0() } } }
    }
    /// Those a video can be given, as they were last read from YouTube.
    private(set) var categories: [Category] = []
    /// What is shown of the Google API client: its ID and the last characters of its secret.
    private(set) var client: (id: String, ending: String)?
    /// Why the client's secret could not be read from the Keychain.
    private(set) var keychainProblem: String?
    /// The ones that were not removed.
    var present: [Channel] { list.filter { $0.status != .removed } }
    var isConnecting: Bool { connecting != nil }
    /// Called with the ID of a channel before it is marked as removed.
    @ObservationIgnored var removing: [(String) async -> Void] = []
    /// Called when a channel was connected, lost its sign-in, was signed in to again or was removed.
    @ObservationIgnored var statusChanged: [() -> Void] = []

    private var connecting: Task<Connected, any Error>?
    @ObservationIgnored private let youtube: YouTube
    @ObservationIgnored private let store: ClientStore
    @ObservationIgnored private let file: URL
    @ObservationIgnored private let pictures: URL
    @ObservationIgnored private let open: @MainActor (URL) -> Void

    private struct Stored: Codable {
        var channels: [Channel]
        var categories: [Category]?
    }

    /// `open` shows Google's page in the browser.
    init(places: Places, youtube: YouTube, open: @escaping @MainActor (URL) -> Void = { Outside.open($0) }) {
        self.youtube = youtube
        self.open = open
        store = ClientStore(places)
        file = places.support.appending(path: "channels.json")
        pictures = places.support.appending(path: "channels", directoryHint: .isDirectory)
        do {
            client = try store.read().map(Self.shown)
        } catch {
            keychainProblem = error.localizedDescription
        }
        if let stored = try? JSONFile.read(Stored.self, from: file) {
            list = stored.channels
            categories = stored.categories ?? []
        } else {
            // A list that cannot be read is kept under another name.
            try? FileManager.default.moveItem(
                at: file, to: places.support.appending(path: "channels \(UUID().uuidString).json"))
        }
        youtube.lost = { [weak self] in self?.lost($0) }
    }

    // MARK: The client

    /// Google ties every sign-in to its client, so all channels need a new one afterwards.
    func enterClient(id: String, secret: String) throws {
        let client = GoogleClient(id: id, secret: secret)
        try store.write(client)
        self.client = Self.shown(client)
        keychainProblem = nil
        try forgetSignIns()
    }

    /// All channels need a new sign-in afterwards.
    func removeClient() throws {
        try store.remove()
        client = nil
        keychainProblem = nil
        try forgetSignIns()
    }

    private func forgetSignIns() throws {
        cancelConnecting()
        for channel in list { lost(channel.id) }
        for channel in list { try youtube.forget(channel.id) }
    }

    private static func shown(_ client: GoogleClient) -> (id: String, ending: String) {
        (client.id, Keychain.ending(of: client.secret))
    }

    // MARK: The list

    func channel(_ id: String) -> Channel? {
        list.first { $0.id == id }
    }

    func name(of owner: Owner) -> String {
        guard let id = owner.channel else { return "Other" }
        return channel(id)?.name ?? id
    }

    func update(_ id: String, _ change: (inout Channel) -> Void) throws {
        guard let index = list.firstIndex(where: { $0.id == id }) else { return }
        var list = list
        change(&list[index])
        try save(list)
    }

    /// Google no longer accepts the channel's sign-in.
    func lost(_ id: String) {
        guard let index = list.firstIndex(where: { $0.id == id && $0.status == .connected }) else { return }
        list[index].status = .needsSignIn
        // When the disk is full the mark is there all the same, so that nothing goes on asking with the old sign-in.
        try? save(list)
    }

    /// Its record stays, and nothing changes on YouTube.
    func remove(_ id: String) async throws {
        for call in removing { await call(id) }
        try youtube.forget(id)
        try update(id) { $0.status = .removed }
    }

    /// Asks YouTube for the name, handle and picture of every connected channel. What fails keeps the last ones.
    func readAgain() async {
        for channel in list where channel.status == .connected {
            guard let facts = try? await youtube.channel(channel.id) else { continue }
            try? take(facts, picture: await load(facts.picture))
        }
    }

    private func load(_ picture: URL?) async -> Data? {
        guard let picture else { return nil }
        return try? await youtube.picture(at: picture)
    }

    /// Puts what YouTube says now in place of what it said before. Without a picture the last one stays.
    private func take(_ facts: ChannelFacts, picture data: Data?) throws {
        guard let before = channel(facts.id) else { return }
        let picture = data.flatMap { keepPicture($0, of: facts.id) } ?? before.picture
        try update(facts.id) {
            $0.name = facts.name
            $0.handle = facts.handle
            $0.picture = picture
        }
        if let old = self.picture(before), before.picture != picture { try? FileManager.default.removeItem(at: old) }
    }

    func picture(_ channel: Channel) -> URL? {
        channel.picture.isEmpty ? nil : pictures.appending(path: channel.picture)
    }

    // MARK: Identities

    func identity(of owner: Owner) -> Identity? {
        owner.channel.flatMap(channel)?.identity
    }

    /// Pictures given by their full path are copied into the app's data. No copy is ever deleted, since an agent may still
    /// be looking at it.
    func setIdentity(_ identity: Identity, for id: String) throws {
        var identity = identity
        identity.about = identity.about.trimmingCharacters(in: .whitespacesAndNewlines)
        if identity.about.isEmpty { throw IdentityProblem.noAbout }
        if identity.language.isBlank { throw IdentityProblem.noLanguage }
        identity.pictures = try identity.pictures.map(kept)
        try update(id) { $0.identity = identity }
    }

    /// Where a picture of an identity is: in the app's data, or where the user has it until the identity is saved.
    func identityPicture(_ name: String) -> URL {
        name.hasPrefix("/") ? URL(filePath: name) : pictures.appending(path: name)
    }

    private func kept(_ picture: String) throws -> String {
        let file = identityPicture(picture)
        if file.deletingLastPathComponent().standardizedFileURL.path == pictures.standardizedFileURL.path {
            return file.lastPathComponent
        }
        let data = try Data(contentsOf: file)
        guard SmallPicture.read(file) != nil else { throw Styles.Problem.notAPicture }
        try FileManager.default.createDirectory(at: pictures, withIntermediateDirectories: true)
        return try pictures.appending(path: file.lastPathComponent.asFileName).withFreeName {
            try data.write(to: $0, options: .withoutOverwriting)
        }.lastPathComponent
    }

    private func save(_ channels: [Channel]) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONFile.write(Stored(channels: channels, categories: categories), to: file)
        list = channels
    }

    // MARK: What a form offers

    /// Reads the playlists a channel has now. The forms of its videos follow them.
    @discardableResult
    func readPlaylists(of id: String) async throws -> [Playlist] {
        let playlists = try await youtube.playlists(of: id)
        try update(id) { $0.playlists = playlists }
        return playlists
    }

    /// Reads YouTube's categories for the Mac's region.
    @discardableResult
    func readCategories(for id: String) async throws -> [Category] {
        categories = try await youtube.categories(region: Locale.current.region?.identifier ?? "US", for: id)
        try save(list)
        return categories
    }

    // MARK: Connecting

    /// Has the user sign in at Google, and connects the channel they pick there.
    func connect() async throws -> Connected {
        guard let client = try store.read() else { throw ConnectProblem.noClient }
        cancelConnecting()
        let work = Task { try await signIn(with: client) }
        connecting = work
        defer { if connecting == work { connecting = nil } }
        return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
    }

    func cancelConnecting() {
        connecting?.cancel()
        connecting = nil
    }

    private func signIn(with client: GoogleClient) async throws -> Connected {
        let tokens = try await youtube.signIn(with: client, open: open)
        let facts = try await youtube.channel(using: tokens.access)
        let picture = await load(facts.picture)
        try Task.checkCancellation()
        do {
            try youtube.keep(tokens, for: facts.id)
        } catch {
            throw ConnectProblem.notKept(error.localizedDescription)
        }
        guard let before = channel(facts.id) else {
            let file = picture.flatMap { keepPicture($0, of: facts.id) } ?? ""
            try save(list + [Channel(id: facts.id, name: facts.name, handle: facts.handle, picture: file)])
            return .new(facts.id)
        }
        try take(facts, picture: picture)
        try update(facts.id) { $0.status = .connected }
        return before.status == .removed ? .back(facts.id) : .renewed(facts.id)
    }

    /// Gives the name of the file, which is the one from before when the picture is the same.
    private func keepPicture(_ data: Data, of id: String) -> String? {
        if let before = channel(id), let file = picture(before), (try? Data(contentsOf: file)) == data { return before.picture }
        let name = UUID().uuidString
        do {
            try FileManager.default.createDirectory(at: pictures, withIntermediateDirectories: true)
            try data.write(to: pictures.appending(path: name), options: .atomic)
            return name
        } catch {
            return nil
        }
    }
}
