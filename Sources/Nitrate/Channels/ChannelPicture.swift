import SwiftUI

/// A channel's picture, round as on YouTube, or a symbol while there is none.
struct ChannelPicture: View {
    @Environment(AppModel.self) private var model
    @Local private var picture: CGImage?
    let channel: Channel
    let size: Double

    init(channel: Channel, size: Double) {
        self.channel = channel
        self.size = size
    }

    var body: some View {
        let file = model.channels.picture(channel)
        Group {
            if let picture {
                Image(nsImage: NSImage(cgImage: picture, size: .zero)).resizable().scaledToFill()
            } else {
                Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(.circle)
        .accessibilityHidden(true)
        .task(id: file) { picture = await SmallPicture.load(file) }
    }
}

/// Says that a channel needs a new sign-in.
struct NeedsSignIn: View {
    let channel: Channel

    var body: some View {
        Label(ChannelStatus.needsSignIn.title, systemImage: "exclamationmark.triangle.fill")
            .foregroundStyle(.orange)
            .help("Sign in again to post to “\(channel.name)” or change its videos on YouTube.")
    }
}

extension ChannelStatus {
    var title: String {
        switch self {
        case .connected: "Connected"
        case .needsSignIn: "Needs sign-in"
        case .removed: "Removed"
        }
    }
}
