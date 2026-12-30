import SwiftUI

/// A channel with its identity and its videos, or with the fields of its identity.
struct ChannelPage: View {
    @Environment(AppModel.self) private var model
    let channel: Channel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                ChannelPicture(channel: channel, size: 52)
                VStack(alignment: .leading, spacing: 3) {
                    Text(channel.name).font(.title2.bold())
                    HStack(spacing: 10) {
                        if let handle = channel.handle { Text(handle) }
                        if channel.status == .needsSignIn {
                            NeedsSignIn(channel: channel)
                        } else {
                            Text(channel.status.title)
                        }
                    }
                    .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                Spacer()
                if channel.status == .needsSignIn {
                    Button("Sign in again…") { Task { await model.connectChannel(again: channel) } }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 14)
            if model.identityIsOpen {
                Divider()
                VStack(alignment: .leading, spacing: 3) {
                    Text("Channel identity").font(.headline)
                    Text(
                        channel.identity == nil
                            ? "Tell your agent about “\(channel.name)” here or ask it to fill this in. You can change it later."
                            : "Your agent uses this identity unless you ask for something different. Changes won’t affect videos you’ve already made."
                    )
                    .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.top, 14)
                IdentityFields(channel: channel)
            } else {
                IdentitySummary(identity: channel.identity).padding(.horizontal, 20).padding(.bottom, 14)
                Divider()
                VideoList(owner: .channel(channel.id))
            }
        }
        .navigationTitle(channel.name)
        .toolbar(removing: .title)
    }
}

/// What an identity says, with the button that opens its fields.
private struct IdentitySummary: View {
    @Environment(AppModel.self) private var model
    let identity: Identity?

    var body: some View {
        HStack(alignment: identity == nil ? .center : .top, spacing: 16) {
            if let identity {
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 5) {
                    line("About", identity.about, limit: 2)
                    line("Style", identity.styles.map { model.styles.resolve($0).name }.formatted(.list(type: .and, width: .narrow)))
                    line("Vibe", identity.vibe)
                    line("Language", Language.named(identity.language)?.name ?? identity.language)
                    line("Voice", identity.voice?.title ?? "")
                    line("Usual kind", identity.usualKind?.title ?? "")
                    line("Anything else", identity.anythingElse, limit: 2)
                    if !identity.pictures.isEmpty {
                        GridRow {
                            Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                            HStack(spacing: 6) {
                                ForEach(identity.pictures.prefix(8), id: \.self) {
                                    SmallPicture(file: model.channels.identityPicture($0), symbol: "photo", width: 48)
                                }
                            }
                        }
                    }
                }
                Spacer(minLength: 0)
                Button("Edit…") { model.identityIsOpen = true }.accessibilityHint("Channel identity")
            } else {
                Text("This channel has no identity yet. Your agent will go by your request alone.")
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button("Add channel identity…") { model.identityIsOpen = true }
            }
        }
        .padding(14)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
    }

    @ViewBuilder private func line(_ label: String, _ value: String, limit: Int = 1) -> some View {
        if !value.isBlank {
            GridRow {
                Text(label).foregroundStyle(.secondary)
                Text(value).lineLimit(limit)
            }
        }
    }
}

extension VoiceChoice {
    var title: String {
        switch self {
        case .voice(_, let name): name
        case .noVoice: "No voice"
        }
    }
}

extension Kind {
    var title: String {
        switch self {
        case .short: "Short"
        case .normal: "Normal video"
        }
    }
}
