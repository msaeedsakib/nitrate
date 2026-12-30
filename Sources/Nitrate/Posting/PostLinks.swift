import SwiftUI

/// Every time a video was put on YouTube, newest first: where it is, when it was posted and when it goes public, and what of it
/// is missing there.
struct PostLinks: View {
    let video: Video

    var body: some View {
        Section("Posts on YouTube") {
            ForEach(video.posts.reversed()) { post in
                LabeledContent {
                    HStack(spacing: 12) {
                        Text(post.link.absoluteString).textSelection(.enabled).fixedSize()
                        Button("Open on YouTube…") { Outside.open(post.link) }
                    }
                } label: {
                    Text("Posted on \(post.posted.formatted(date: .abbreviated, time: .shortened))")
                    if post.deleted {
                        Text("Deleted on YouTube")
                    } else if let date = post.goesPublic {
                        Text("Goes public on \(date.formatted(date: .abbreviated, time: .shortened))")
                    }
                }
                if !post.deleted { MissingParts(video: video, post: post) }
            }
        }
    }
}

/// The parts of a post that are on their way to YouTube, and those that did not get through, with a button to try each again.
struct MissingParts: View {
    @Environment(AppModel.self) private var model
    let video: Video
    let post: Post

    var body: some View {
        let channel = model.channels.channel(post.channel)
        let waiting = model.followUps.waiting(for: post.id)
        if let channel, channel.status == .needsSignIn, !waiting.isEmpty {
            Text("Waiting for you to sign in to “\(channel.name)”").foregroundStyle(.secondary)
        } else {
            ForEach(waiting, id: \.self) { Text(sentence(for: $0)).foregroundStyle(.secondary) }
        }
        ForEach(post.undone.filter { undone in !waiting.contains { $0.isSame(as: undone.part) } }, id: \.part) { undone in
            VStack(alignment: .leading, spacing: 4) {
                Label(title(of: undone.part), systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(undone.reason)
                    .foregroundStyle(.secondary)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(undone.reason)
                Button("Try again") { Task { await model.followUps.retry(undone.part, of: post.id, in: video.id) } }
                    .controlSize(.small)
                    .padding(.top, 2)
                    .disabled(channel?.status != .connected)
                    .help(help(for: undone.part, on: channel))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func sentence(for part: Undone.Part) -> String {
        switch part {
        case .thumbnail where video.kind == .short:
            "Nitrate will send the thumbnail once YouTube finishes processing this Short."
        case .thumbnail: "Sending the thumbnail"
        case .playlist(let playlist): "Adding the video to “\(playlist.title)”"
        }
    }

    private func title(of part: Undone.Part) -> String {
        switch part {
        case .thumbnail: "Couldn’t set the thumbnail"
        case .playlist(let playlist): "Couldn’t add the video to “\(playlist.title)”"
        }
    }

    private func help(for part: Undone.Part, on channel: Channel?) -> String {
        let name = channel?.name ?? post.channel
        return switch (channel?.status, part) {
        case (.needsSignIn, _): "Sign in again to “\(name)” to change this post on YouTube."
        case (.removed, _), (nil, _): "This channel was removed. Reconnect “\(name)” to change this post on YouTube."
        case (.connected, .thumbnail): "Try sending the thumbnail again"
        case (.connected, .playlist(let playlist)): "Try adding the video to “\(playlist.title)” again"
        }
    }
}
