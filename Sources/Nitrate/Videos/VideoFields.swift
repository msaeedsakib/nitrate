import SwiftUI

/// The fields of a video, or of a new one that is created with a button. A video that is there saves every change by itself.
struct VideoFields: View {
    @Environment(AppModel.self) private var model
    @Local private var deletion: Deletion?
    let video: UUID?
    let channel: String?

    init(video: UUID?, channel: String? = nil) {
        self.video = video
        self.channel = channel
    }

    var body: some View {
        Group {
            if let video = video.flatMap(model.library.video) {
                StoredVideo(video: video)
                    .id(video.id)
                    .navigationTitle(video.name)
                    .toolbar {
                        Button("Delete video…", systemImage: "trash") {
                            deletion = Deletion(name: video.name) { try await model.library.delete(video.id) }
                        }
                    }
                    .asks(for: $deletion)
            } else if video == nil {
                UncreatedVideo(channel: channel)
            }
        }
        .toolbar { BackToVideos() }
    }
}

/// The same fields over the editor of a video that is made.
struct VideoDetails: View {
    @Environment(\.dismiss) private var dismiss
    let video: Video

    var body: some View {
        VStack(spacing: 0) {
            Text("Video details").font(.headline).padding(.top, 16)
            StoredVideo(video: video)
            Divider()
            Button("Done") { dismiss() }
                .keyboardShortcut(.defaultAction)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(16)
        }
        .frame(width: 560, height: 650)
    }
}

private struct UncreatedVideo: View {
    @Environment(AppModel.self) private var model
    @Local private var name = ""
    @Local private var owner: Owner?
    /// Until one is picked, the usual kind of the channel is taken.
    @Local private var pickedKind: Kind?
    @Local private var shape: Shape?
    @Local private var request = ""
    @Local private var style: StyleChoice?
    @Local private var files: [URL] = []
    @Local private var failure: String?

    init(channel: String?) {
        _owner = Local(initialValue: channel.map { .channel($0) })
    }

    /// Nothing without a channel.
    private var kind: Kind? {
        guard let owner, owner != .other else { return nil }
        return pickedKind ?? model.channels.identity(of: owner)?.usualKind
    }

    private var missing: [String] {
        var missing: [String] = []
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { missing.append("a name") }
        if owner == nil { missing.append("who it’s for") }
        if owner?.channel != nil {
            if kind == nil { missing.append("a kind of video") }
        } else if shape == nil {
            missing.append("a shape")
        }
        return missing
    }

    var body: some View {
        Fields(
            name: $name, owner: $owner, kind: Binding(get: { kind }, set: { pickedKind = $0 }), shape: $shape,
            request: $request, style: $style, files: files,
            add: { new in files += new.filter { !files.contains($0) } },
            remove: { file in files.removeAll { $0 == file } }
        )
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack {
                if !missing.isEmpty {
                    Text("Choose \(missing.formatted()) to continue.").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Create video", action: create)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(!missing.isEmpty)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(.bar)
        }
        .navigationTitle("New video")
        .alert("Couldn’t create the video", because: $failure)
    }

    private func create() {
        guard let owner, let shape = kind?.shape ?? shape else { return }
        do {
            let video = try model.library.create(
                NewVideo(name: name, owner: owner, kind: kind, shape: shape, request: request, style: style))
            model.add(files, to: video.id)
            model.page = .video(video.id)
        } catch {
            failure = error.localizedDescription
        }
    }
}

private struct StoredVideo: View {
    @Environment(AppModel.self) private var model
    /// What stands in the name's field while it is typed in, and the name from before, which comes back when it is emptied.
    @Local private var typed: (name: String, before: String)?
    @Local private var failure: String?
    /// Why it could not be moved.
    @Local private var notMoved: String?
    let video: Video

    private var owner: Binding<Owner?> {
        Binding(
            get: { (model.library.video(video.id) ?? video).owner },
            set: { owner in
                guard let owner else { return }
                do { try model.library.move(video.id, to: owner) } catch { notMoved = error.localizedDescription }
            })
    }

    private var name: Binding<String> {
        Binding(
            get: { typed?.name ?? video.name },
            set: { name in
                let before = typed?.before ?? video.name
                typed = (name, before)
                let isEmpty = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                save { $0.name = isEmpty ? before : name }
            })
    }

    var body: some View {
        Fields(
            name: name, owner: owner, kind: stored(\.kind), shape: Binding(stored(\.shape)), request: stored(\.request),
            style: stored(\.style), whyItStays: model.library.canMove(video), isMade: video.current != nil,
            files: video.files.map { video.folder.appending(path: "files/\($0)") }, notCopied: model.notCopied[video.id] ?? [],
            nameLeft: { typed = nil },
            add: { model.add($0, to: video.id) },
            remove: { file in attempt { try model.library.removeFile(file.lastPathComponent, from: video.id) } }
        )
        .alert("Couldn’t save your changes", because: $failure)
        .alert("Couldn’t move “\(video.name)”", because: $notMoved)
        .onDisappear { model.notCopied[video.id] = nil }
    }

    private func stored<Value>(_ field: WritableKeyPath<Video, Value> & Sendable) -> Binding<Value> {
        Binding(
            get: { (model.library.video(video.id) ?? video)[keyPath: field] },
            set: { value in save { $0[keyPath: field] = value } })
    }

    private func save(_ change: (inout Video) -> Void) {
        attempt { try model.library.update(video.id, change) }
    }

    private func attempt(_ change: () throws -> Void) {
        do { try change() } catch { failure = error.localizedDescription }
    }
}

private struct Fields: View {
    @Environment(AppModel.self) private var model
    @FocusState private var isNaming: Bool
    @Binding var name: String
    @Binding var owner: Owner?
    @Binding var kind: Kind?
    @Binding var shape: Shape?
    @Binding var request: String
    @Binding var style: StyleChoice?
    /// Why the owner cannot be changed.
    var whyItStays: String?
    /// Then the kind and the shape are fixed.
    var isMade = false
    let files: [URL]
    var notCopied: [(file: URL, reason: String)] = []
    var nameLeft = {}
    let add: ([URL]) -> Void
    let remove: (URL) -> Void

    var body: some View {
        SwiftUI.Form {
            Section {
                TextField(text: $name, prompt: Text("A name just for Nitrate")) { needed("Name", name.isEmpty) }
                    .focused($isNaming)
                    .onSubmit(nameLeft)
                if let owner, let whyItStays {
                    fixed("For", model.channels.name(of: owner), whyItStays)
                } else {
                    Picker(selection: $owner) {
                        if owner == nil { Text("Choose a channel or Other").tag(Owner?.none) }
                        ForEach(owners, id: \.self) { Text(model.channels.name(of: $0)).tag(Owner?.some($0)) }
                    } label: {
                        needed("For", owner == nil)
                    }
                }
                if owner?.channel != nil {
                    if isMade {
                        fixed(
                            "Kind", kind?.title ?? "",
                            "You can’t change the kind once your agent has made the video. Ask your agent to make a second video in the other shape."
                        )
                    } else {
                        Picker(selection: $kind) {
                            ForEach([Kind.short, .normal], id: \.self) { Text($0.title).tag(Kind?.some($0)) }
                        } label: {
                            needed("Kind", kind == nil)
                        }
                        .pickerStyle(.radioGroup)
                    }
                } else if isMade {
                    fixed("Shape", shape?.title ?? "", "You can’t change the shape once your agent has made the video.")
                } else {
                    Picker(selection: $shape) {
                        ForEach([Shape.vertical, .horizontal], id: \.self) { Text($0.title).tag(Shape?.some($0)) }
                    } label: {
                        needed("Shape", shape == nil)
                    }
                    .pickerStyle(.radioGroup)
                }
            }
            Section("Request") {
                LongText(
                    label: "Request", hint: "Describe the video you’d like your agent to make.", text: $request, height: 120)
            }
            Section {
                StylePicker(style: $style)
            }
            Section {
                ForEach(files, id: \.self) { file in
                    HStack {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: file.path)).resizable().frame(width: 20, height: 20)
                        Text(file.lastPathComponent).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button("Remove", systemImage: "xmark") { remove(file) }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                            .help("Remove")
                    }
                }
                ForEach(notCopied, id: \.file) { file, reason in
                    Label("Couldn’t copy “\(file.lastPathComponent)”. \(reason)", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
                Button("Add files…") { Task { add(await Outside.chooseFiles()) } }
            } header: {
                Text("Files")
                Text("Click Add files or drag in footage, pictures, logos or audio for your agent to use. Nitrate copies the files.")
            }
        }
        .formStyle(.grouped)
        // On top, since a text would take a file that is dropped on it and write down its path.
        .overlay {
            Color.clear.dropDestination(for: URL.self) { files, _ in
                add(files.filter(\.isFileURL))
                return true
            }
        }
        .onChange(of: isNaming) { if !isNaming { nameLeft() } }
    }

    /// A video of a channel that was removed keeps it, though it is no longer offered.
    private var owners: [Owner] {
        let offered = model.channels.present.map { Owner.channel($0.id) } + [.other]
        return if let owner, !offered.contains(owner) { [owner] + offered } else { offered }
    }

    private func fixed(_ label: String, _ value: String, _ why: String) -> some View {
        LabeledContent {
            Text(value)
        } label: {
            Text(label)
            Text(why)
        }
    }

    private func needed(_ label: String, _ isMissing: Bool) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
            if isMissing { Text("Required").font(.caption).foregroundStyle(.secondary) }
        }
    }
}

extension AppModel {
    /// Copies files the user chose into a video. Its page names those that could not be copied.
    fileprivate func add(_ files: [URL], to video: UUID) {
        guard !files.isEmpty else { return }
        Task { notCopied[video] = await library.addFiles(files, to: video).failed }
    }
}

extension Shape {
    fileprivate var title: String {
        switch self {
        case .vertical: "Vertical (1080 × 1920)"
        case .horizontal: "Horizontal (1920 × 1080)"
        }
    }
}

extension View {
    /// Says that something did not work and why.
    func alert(_ title: String, because reason: Binding<String?>) -> some View {
        alert(
            title, isPresented: Binding(get: { reason.wrappedValue != nil }, set: { if !$0 { reason.wrappedValue = nil } }),
            presenting: reason.wrappedValue
        ) { _ in
        } message: {
            Text($0)
        }
    }
}
