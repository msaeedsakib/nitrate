import SwiftUI

/// The page of the channels, where they are connected and removed.
struct ChannelList: View {
    @Environment(AppModel.self) private var model
    @Local private var removal: Channel?
    @Local private var failure: (name: String, reason: String)?

    var body: some View {
        let channels = model.channels.present
        List(channels) { channel in
            Row(name: channel.name, open: { open(channel) }) {
                ChannelPicture(channel: channel, size: 44)
                VStack(alignment: .leading, spacing: 3) {
                    Text(channel.name).font(.headline)
                    if let handle = channel.handle { Text(handle).foregroundStyle(.secondary) }
                }
                Spacer()
                Group {
                    if channel.status == .needsSignIn {
                        NeedsSignIn(channel: channel)
                    } else {
                        Text(channel.status.title)
                    }
                }
                .frame(width: 130, alignment: .leading)
                .foregroundStyle(.secondary)
                Text(count(of: channel)).foregroundStyle(.secondary).monospacedDigit()
                    .frame(width: 130, alignment: .trailing)
            } menu: {
                Button("Open") { open(channel) }
                Button("Sign in again…") { Task { await model.connectChannel(again: channel) } }
                Divider()
                Button("Remove…", role: .destructive) { removal = channel }
            }
        }
        // Without an animation a row that is added stays as low as an empty one.
        .animation(.default, value: channels.map(\.id))
        .overlay {
            if channels.isEmpty { empty }
        }
        .toolbar {
            Button("Connect a channel…", systemImage: "plus", action: connect)
        }
        .alert(
            "Remove “\(removal?.name ?? "")” from Nitrate?",
            isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }), presenting: removal
        ) { channel in
            Button("Remove", role: .destructive) { remove(channel) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text(
                "Nitrate will cancel this channel’s uploads and delete its sign-in from Keychain. Its videos will stay in All videos. Reconnect to use its identity again. Nothing changes on YouTube."
            )
        }
        .alert(
            "Couldn’t remove “\(failure?.name ?? "")” from Nitrate",
            isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } }), presenting: failure
        ) { _ in
        } message: {
            Text($0.reason)
        }
    }

    private func count(of channel: Channel) -> String {
        let count = model.library.videos.count { $0.owner == .channel(channel.id) }
        return count == 1 ? "1 video in Nitrate" : "\(count) videos in Nitrate"
    }

    private func open(_ channel: Channel) {
        model.page = .channel(channel.id)
    }

    private func remove(_ channel: Channel) {
        Task {
            do {
                try await model.channels.remove(channel.id)
            } catch {
                failure = (channel.name, error.localizedDescription)
            }
        }
    }

    private var empty: some View {
        ContentUnavailableView {
            Label("No channels yet", systemImage: "person.2.crop.square.stack")
        } description: {
            Text(
                "Click Connect a channel to sign in with Google and choose a YouTube channel. You can also make videos for Other without connecting a channel."
            )
        } actions: {
            Button("Connect a channel…", action: connect).buttonStyle(.borderedProminent)
        }
    }

    private func connect() {
        Task { await model.connectChannel() }
    }
}

/// Stands over the window while the user is at Google's page in the browser.
struct WaitingForGoogle: View {
    let channels: Channels

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "person.badge.key").font(.largeTitle).foregroundStyle(.secondary).accessibilityHidden(true)
            Text("Waiting for Google").font(.headline)
            Text(
                "Choose your Google account and YouTube channel in your browser. If you closed the page, cancel here and try again."
            )
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            Button("Cancel", role: .cancel) { channels.cancelConnecting() }
                .keyboardShortcut(.cancelAction)
                .padding(.top, 8)
        }
        .padding(24)
        .frame(width: 360)
        .interactiveDismissDisabled()
    }
}
