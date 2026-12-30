import SwiftUI

/// How far a list of YouTube's is that is read when the form opens.
private enum Reading {
    case going, done
    case failed(any Error)

    /// With a note for each case. A failure ends with its reason.
    func note(going: String, signIn: String, failed: String) -> String? {
        switch self {
        case .going: going
        case .done: nil
        case .failed(YouTubeProblem.signInLost): signIn
        case .failed(let error): "\(failed) \(error.localizedDescription)"
        }
    }

    @MainActor
    static func result(of read: () async throws -> Void) async -> Reading {
        do {
            try await read()
            return .done
        } catch {
            return .failed(error)
        }
    }
}

/// The channel's playlists, of which any number can be chosen.
struct PlaylistsField: View {
    @Environment(AppModel.self) private var model
    @Local private var reading = Reading.going
    @Local private var isOpen = false
    /// The channel's ID.
    let channel: String?
    let chosen: [Playlist]
    let choose: ([Playlist]) -> Void

    private var known: Channel? { channel.flatMap(model.channels.channel) }

    private var offered: [Playlist] {
        if case .done = reading { known?.playlists ?? [] } else { [] }
    }

    private var note: String? {
        if case .done = reading, offered.isEmpty { return "This channel has no playlists yet." }
        return reading.note(
            going: "Getting playlists from YouTube", signIn: "Sign in again to see this channel’s playlists.",
            failed: "Couldn’t load the playlists. Your choices are still here.")
    }

    var body: some View {
        LabeledContent {
            Button("Select playlists…") { isOpen = true }
                .disabled(offered.isEmpty)
                .popover(isPresented: $isOpen, arrowEdge: .trailing) { list }
        } label: {
            Text("Playlists")
            Text(chosen.isEmpty ? "No playlists selected" : chosen.map(\.title).joined(separator: ", "))
            if let note { Text(note) }
        }
        // Again when the user has signed in.
        .task(id: known?.status) {
            guard let channel else { return }
            reading = await .result { try await model.channels.readPlaylists(of: channel) }
        }
    }

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(offered) { playlist in
                    Toggle(
                        playlist.title,
                        isOn: Binding(
                            get: { chosen.contains { $0.id == playlist.id } },
                            set: { isOn in choose(chosen.filter { $0.id != playlist.id } + (isOn ? [playlist] : [])) }))
                }
            }
            .toggleStyle(.checkbox)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
        .frame(width: 280)
        .frame(maxHeight: 320)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// One of YouTube's categories, or YouTube's own choice.
struct CategoryField: View {
    @Environment(AppModel.self) private var model
    @Local private var reading = Reading.going
    /// The ID of the channel whose sign-in reads them.
    let channel: String?
    @Binding var category: CategoryChoice

    private var offered: [Category] {
        if case .done = reading { model.channels.categories } else { [] }
    }

    private var note: String? {
        if case .done = reading, offered.isEmpty { return "No categories are available for your region." }
        return reading.note(
            going: "Getting categories from YouTube", signIn: "Sign in again to see YouTube’s categories.",
            failed: "Couldn’t load the categories. Your choice is still here.")
    }

    var body: some View {
        Picker(selection: $category) {
            Text("Let YouTube choose").tag(CategoryChoice.leftToYouTube)
            // The present one can always be seen, also when the list cannot be read or does not have it.
            if case .id(let id) = category, !offered.contains(where: { $0.id == id }) {
                Text(model.channels.categories.first { $0.id == id }?.title ?? id).tag(category)
            }
            Divider()
            ForEach(offered) { Text($0.title).tag(CategoryChoice.id($0.id)) }
        } label: {
            Text("Category")
            if let note { Text(note) }
        }
        .task(id: channel.flatMap(model.channels.channel)?.status) {
            guard let channel else { return }
            reading = await .result { try await model.channels.readCategories(for: channel) }
        }
    }
}
