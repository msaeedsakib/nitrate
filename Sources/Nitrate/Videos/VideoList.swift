import SwiftUI

/// The videos of one owner, or all of them, newest first. Damaged folders have no owner and stand above all videos.
struct VideoList: View {
    @Environment(AppModel.self) private var model
    @Local private var deletion: Deletion?
    let owner: Owner?

    init(owner: Owner?) {
        self.owner = owner
    }

    private var videos: [Video] {
        owner == nil ? model.library.videos : model.library.videos.filter { $0.owner == owner }
    }

    private var damaged: [URL] {
        owner == nil ? model.library.damaged : []
    }

    var body: some View {
        List {
            ForEach(damaged, id: \.self) { folder in
                DamagedRow(folder: folder) {
                    deletion = Deletion(name: folder.lastPathComponent) { try model.library.delete(folder: folder) }
                }
            }
            ForEach(videos) { video in
                VideoRow(video: video) {
                    deletion = Deletion(name: video.name) { try await model.library.delete(video.id) }
                }
            }
        }
        // Without an animation a row that is added stays as low as an empty one.
        .animation(.default, value: videos.map(\.id))
        .animation(.default, value: damaged)
        .overlay {
            if videos.isEmpty && damaged.isEmpty { empty }
        }
        .toolbar {
            // The channel's page has no title in the bar that would keep the button at the right.
            ToolbarSpacer(.flexible)
            ToolbarItem {
                Button("New video", systemImage: "plus") { model.page = .newVideo(channel: owner?.channel) }
            }
        }
        .asks(for: $deletion)
    }

    private var empty: some View {
        ContentUnavailableView {
            Label(owner == .other ? "No videos in Other" : "No videos yet", systemImage: owner == .other ? "tray" : "film.stack")
        } description: {
            switch owner {
            case nil: Text("Start a new video here or ask your connected agent to make one.")
            case .other:
                Text(
                    "For a video without a YouTube channel, choose Other when you start a new video or ask your connected agent to make one for Other."
                )
            case .channel(let id):
                Text("Click New video or ask your agent to make a video for “\(model.channels.name(of: .channel(id)))”.")
            }
        } actions: {
            HStack {
                Button("New video") { model.page = .newVideo(channel: owner?.channel) }.buttonStyle(.borderedProminent)
                Button("Connect an agent") { model.page = .connectAgent }
            }
        }
    }
}

private struct VideoRow: View {
    @Environment(AppModel.self) private var model
    let video: Video
    let delete: () -> Void

    var body: some View {
        Row(name: video.name, open: open) {
            ListPicture(picture: model.pictures.picture(of: video), symbol: "film")
            VStack(alignment: .leading, spacing: 3) {
                Text(video.name).font(.headline)
                Text(model.channels.name(of: video.owner)).foregroundStyle(.secondary)
            }
            .layoutPriority(1)
            Spacer()
            if let failed = model.line.failed(.upload, for: video.id) {
                failure("Upload failed", because: failed.reason)
            }
            if let failed = model.line.failed(.save, for: video.id) {
                failure("Save failed", because: failed.reason)
            }
            Group {
                Text(video.status.title).frame(width: 100, alignment: .leading)
                Text(model.pictures.length(of: video).map { Duration.seconds($0).formatted(.time(pattern: .minuteSecond)) } ?? "")
                    .frame(width: 50, alignment: .trailing)
                Text(video.created.formatted(date: .abbreviated, time: .omitted)).frame(width: 100, alignment: .trailing)
            }
            .foregroundStyle(.secondary)
            .monospacedDigit()
        } menu: {
            Button("Open", action: open)
            FolderItems(folder: video.folder, delete: delete)
        }
    }

    /// The reason takes only the room that the names leave.
    private func failure(_ title: String, because reason: String?) -> some View {
        VStack(alignment: .trailing, spacing: 3) {
            Label(title, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).fixedSize()
            if let reason { Text(reason).font(.caption).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: 260, alignment: .trailing)
        .padding(.trailing, 8)
        .help(reason ?? title)
    }

    private func open() {
        model.page = .video(video.id)
    }
}

/// What the menu of a video and of a damaged folder have in common.
private struct FolderItems: View {
    let folder: URL
    let delete: () -> Void

    var body: some View {
        Button("Show in Finder") { Outside.show(folder) }
        Divider()
        Button("Delete…", role: .destructive, action: delete)
    }
}

private struct DamagedRow: View {
    let folder: URL
    let delete: () -> Void

    var body: some View {
        Row(name: folder.lastPathComponent, open: nil) {
            ListPicture(picture: nil, symbol: "exclamationmark.triangle")
            VStack(alignment: .leading, spacing: 3) {
                Text(folder.lastPathComponent).font(.headline)
                Text("Nitrate can’t read this video’s folder, but you can view it in Finder or delete it.")
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer()
            Label("Unreadable", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).fixedSize()
        } menu: {
            FolderItems(folder: folder, delete: delete)
        }
    }
}

extension Status {
    var title: String {
        switch self {
        case .notMade: "Not made yet"
        case .ready: "Ready"
        case .posted: "Posted"
        case .saved: "Saved"
        }
    }
}
