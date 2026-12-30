import SwiftUI

/// The page of the channels, where they are connected.
struct ChannelList: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let channels = model.channels.list.filter { $0.status != .removed }
        List(channels) { channel in
            Row(name: channel.name, open: { model.page = .channel(channel.id) }) {
                SmallPicture(file: model.channels.picture(channel), symbol: "person.crop.square")
                VStack(alignment: .leading, spacing: 3) {
                    Text(channel.name).font(.headline)
                    if let handle = channel.handle { Text(handle).foregroundStyle(.secondary) }
                }
                Spacer()
            } menu: {
                Button("Sign in again…") { Task { await model.connectChannel(again: channel) } }
            }
        }
        .overlay {
            if channels.isEmpty { empty }
        }
        .toolbar {
            Button("Connect a channel…", systemImage: "plus", action: connect)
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
