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
        .overlay {
            if videos.isEmpty && damaged.isEmpty { empty }
        }
        .toolbar {
            Button("New video", systemImage: "plus") { model.page = .newVideo(channel: nil) }
        }
        .asks(for: $deletion)
    }

    private var empty: some View {
        ContentUnavailableView {
            Label(owner == nil ? "No videos yet" : "No videos in Other", systemImage: owner == nil ? "film.stack" : "tray")
        } description: {
            Text(
                owner == nil
                    ? "Start a new video here or ask your connected agent to make one."
                    : "For a video without a YouTube channel, choose Other when you start a new video or ask your connected agent to make one for Other."
            )
        } actions: {
            HStack {
                Button("New video") { model.page = .newVideo(channel: nil) }.buttonStyle(.borderedProminent)
                Button("Connect an agent") { model.page = .connectAgent }
            }
        }
    }
}

private struct VideoRow: View {
    @Environment(AppModel.self) private var model
    let video: Video
    let delete: () -> Void

    private var owner: String {
        switch video.owner {
        case .other: "Other"
        case .channel(let id): id
        }
    }

    var body: some View {
        Row(name: video.name, folder: video.folder, open: { model.page = .video(video.id) }, delete: delete) {
            Thumbnail(picture: model.pictures.picture(of: video), symbol: "film")
            VStack(alignment: .leading, spacing: 3) {
                Text(video.name).font(.headline)
                Text(owner).foregroundStyle(.secondary)
            }
            Spacer()
            Group {
                Text(video.status.title).frame(width: 100, alignment: .leading)
                Text(model.pictures.length(of: video).map { Duration.seconds($0).formatted(.time(pattern: .minuteSecond)) } ?? "")
                    .frame(width: 50, alignment: .trailing)
                Text(video.created.formatted(date: .abbreviated, time: .omitted)).frame(width: 100, alignment: .trailing)
            }
            .foregroundStyle(.secondary)
            .monospacedDigit()
        }
    }
}

private struct DamagedRow: View {
    let folder: URL
    let delete: () -> Void

    var body: some View {
        Row(name: folder.lastPathComponent, folder: folder, open: nil, delete: delete) {
            Thumbnail(picture: nil, symbol: "exclamationmark.triangle")
            VStack(alignment: .leading, spacing: 3) {
                Text(folder.lastPathComponent).font(.headline)
                Text("Nitrate can’t read this video’s folder, but you can view it in Finder or delete it.")
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer()
            Label("Unreadable", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).fixedSize()
        }
    }
}

/// A line of the list. A click on it opens it, and its menu is at the right end and under the right mouse button.
private struct Row<Content: View>: View {
    @Local private var pointed = false
    let name: String
    let folder: URL
    let open: (() -> Void)?
    let delete: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 8) {
            if let open {
                Button(action: open) { line }.buttonStyle(.plain)
            } else {
                line
            }
            Menu(name, systemImage: "ellipsis") { items }
                .labelStyle(.iconOnly)
                .menuStyle(.button)
                .buttonStyle(.borderless)
                .menuIndicator(.hidden)
                .fixedSize()
        }
        .padding(.trailing, 8)
        .background(.primary.opacity(pointed && open != nil ? 0.05 : 0), in: .rect(cornerRadius: 8))
        .onHover { pointed = $0 }
        .contextMenu { items }
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets())
    }

    private var line: some View {
        HStack(spacing: 12) { content }
            .lineLimit(1)
            .padding(8)
            .contentShape(.rect)
    }

    @ViewBuilder private var items: some View {
        if let open { Button("Open", action: open) }
        Button("Show in Finder") { Outside.show(folder) }
        Divider()
        Button("Delete…", role: .destructive, action: delete)
    }
}

private struct Thumbnail: View {
    let picture: NSImage?
    let symbol: String

    var body: some View {
        ZStack {
            Rectangle().fill(.quaternary)
            if let picture {
                Image(nsImage: picture).resizable().scaledToFit()
            } else {
                Image(systemName: symbol).font(.title3).foregroundStyle(.secondary)
            }
        }
        .frame(width: 80, height: 45)
        .clipShape(.rect(cornerRadius: 6))
        .accessibilityHidden(true)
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
