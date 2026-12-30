import SwiftUI
import UniformTypeIdentifiers

/// The thumbnail of a video: a moment of it, an own picture, one from its folder, or none.
struct ThumbnailFields: View {
    private enum Chooser: Identifiable {
        case moment, folder

        var id: Self { self }
    }

    @Local private var chooser: Chooser?
    /// Why a file cannot be the thumbnail.
    @Local private var failure: String?
    let video: Video
    /// Its path in the video's folder.
    let thumbnail: String?
    /// Once the video is posted, YouTube's picture shows until another is chosen, and there is no way back to none.
    let posted: PostedForm?
    let set: (String?) -> Void

    var body: some View {
        Section {
            HStack(alignment: .top, spacing: 16) {
                if let picture = posted?.picture, posted?.changes.thumbnail == nil {
                    ListPicture(picture: NSImage(cgImage: picture, size: .zero), symbol: "photo", width: 176)
                } else {
                    SmallPicture(file: thumbnail.map { video.folder.appending(path: $0) }, symbol: "photo", width: 176)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Button("Choose a moment…") { chooser = .moment }.disabled(video.current == nil)
                    Button("Choose picture…") {
                        Task { if let file = await Outside.choosePicture() { await take(file) } }
                    }
                    Button("Choose from the video’s folder…") { chooser = .folder }
                }
                Spacer(minLength: 0)
                if posted != nil {
                } else if thumbnail == nil {
                    Text("Let YouTube choose").foregroundStyle(.secondary)
                } else {
                    Button("Remove thumbnail", systemImage: "xmark") { set(nil) }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help("Remove thumbnail")
                }
            }
            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
        } header: {
            Text("Thumbnail")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                if posted != nil { Text("You can replace a posted video’s thumbnail, but you can’t remove it.") }
                Text("Nitrate copies the picture into the video’s folder.")
            }
            .font(.callout)
            .foregroundStyle(.secondary)
        }
        .sheet(item: $chooser) { chooser in
            switch chooser {
            case .moment: MomentChooser(video: video, choose: choose)
            case .folder: FolderChooser(video: video) { file in Task { await take(file) } }
            }
        }
    }

    private func choose(_ path: String) {
        failure = nil
        set(path)
    }

    private func take(_ file: URL) async {
        do {
            choose(try await Thumbnail.take(file, for: video))
        } catch {
            failure = "Couldn’t use “\(file.lastPathComponent)” as the thumbnail. \(error.localizedDescription)"
        }
    }
}

/// Moves through the video and keeps a moment as a picture.
private struct MomentChooser: View {
    @Environment(\.dismiss) private var dismiss
    @Local private var preview: Preview?
    @Local private var drawing: Task<Void, Never>?
    @Local private var failure: String?
    let video: Video
    let choose: (String) -> Void

    var body: some View {
        VStack(spacing: 12) {
            Text("Choose a moment").font(.headline)
            ZStack {
                Color.clear
                if let preview {
                    PreviewScreen(preview: preview)
                        .aspectRatio(Double(video.shape.width) / Double(video.shape.height), contentMode: .fit)
                }
            }
            if let preview {
                HStack(spacing: 12) {
                    Slider(value: Binding { preview.time } set: { preview.jump(to: $0) }, in: 0...max(preview.end, 0.001)) {
                        Text("Choose a moment")
                    }
                    .labelsHidden()
                    Text(preview.time.onClock).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            Group {
                if let failure {
                    Label("Couldn’t save this moment as a picture. \(failure)", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                } else {
                    Text("Move through the video to find a picture. It’ll stay the same even if you edit the video.")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Use this moment") { drawing = Task { await use() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(preview == nil || drawing != nil)
            }
        }
        .padding(16)
        .frame(width: 560, height: 520)
        .onAppear {
            guard let current = video.current else { return }
            let folder = video.versionFolder(current)
            do { preview = Preview(folder: folder, contents: try Contents.read(folder)) } catch {
                failure = error.localizedDescription
            }
        }
        .onDisappear {
            drawing?.cancel()
            preview?.close()
        }
    }

    private func use() async {
        defer { drawing = nil }
        guard let preview else { return }
        failure = nil
        do {
            choose(try await Thumbnail.moment(preview.time, of: video))
            dismiss()
        } catch is CancellationError {
        } catch {
            failure = error.localizedDescription
        }
    }
}

/// The pictures in the video's folder, the newest first.
private struct FolderChooser: View {
    private struct Found: Identifiable {
        let file: URL
        let picture: CGImage

        var id: URL { file }
    }

    @Environment(\.dismiss) private var dismiss
    @Local private var found: [Found]?
    @Local private var picked: URL?
    let video: Video
    let choose: (URL) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                    ForEach(found ?? []) { found in
                        Button { picked = found.file } label: { cell(found) }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(picked == found.file ? .isSelected : [])
                    }
                }
                .padding(16)
            }
            .overlay {
                if found?.isEmpty == true {
                    ContentUnavailableView("No pictures in this video’s folder yet.", systemImage: "photo")
                }
            }
            Divider()
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Use this picture") {
                    if let picked { choose(picked) }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(picked == nil)
            }
            .padding(16)
        }
        .frame(width: 560, height: 440)
        .task { found = await Self.pictures(of: video) }
    }

    private func cell(_ found: Found) -> some View {
        VStack(spacing: 4) {
            ListPicture(picture: NSImage(cgImage: found.picture, size: .zero), symbol: "photo", width: 150)
                .overlay {
                    if picked == found.file { RoundedRectangle(cornerRadius: 6).strokeBorder(.tint, lineWidth: 3) }
                }
            Text(found.file.lastPathComponent).font(.callout).lineLimit(1).truncationMode(.middle)
        }
        .contentShape(.rect)
    }

    /// Those of the user, the generated ones, those of the current version and those in open working folders. A working folder
    /// begins with copies of what is in the version, which are left out.
    @concurrent
    private static func pictures(of video: Video) async -> [Found] {
        let work = video.work.filter { !$0.closed }.map { video.folder.appending(path: "work/\($0.number)") }
        let folders = ["files", "media"].map { video.folder.appending(path: $0) }
            + [video.current.map(video.versionFolder)].compactMap(\.self) + work
        var seen: Set<[String]> = []
        var pictures: [(file: URL, date: Date)] = []
        for folder in folders {
            let files = FileManager.default.enumerator(
                at: folder, includingPropertiesForKeys: [.contentTypeKey, .fileSizeKey, .addedToDirectoryDateKey],
                options: .skipsHiddenFiles)
            while let file = files?.nextObject() as? URL {
                guard
                    let values = try? file.resourceValues(
                        forKeys: [.contentTypeKey, .fileSizeKey, .addedToDirectoryDateKey]),
                    values.contentType?.conforms(to: .image) == true,
                    seen.insert([file.lastPathComponent, "\(values.fileSize ?? 0)"]).inserted
                else { continue }
                pictures.append((file, values.addedToDirectoryDate ?? .distantPast))
            }
        }
        return pictures.sorted { $0.date > $1.date }.compactMap { file, _ in
            SmallPicture.read(file, longest: 300).map { Found(file: file, picture: $0) }
        }
    }
}
