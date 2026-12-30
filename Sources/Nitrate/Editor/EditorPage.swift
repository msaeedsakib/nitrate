import SwiftUI

/// A video that is made: its picture, its timeline, and at the side what can be changed.
struct EditorPage: View {
    @Environment(AppModel.self) private var model
    @Local private var showsVersions = false
    @Local private var showsDetails = false
    /// Why the video could not go back to a version.
    @Local private var failure: String?
    /// Why a save could not be added to the line.
    @Local private var notStarted: String?
    let video: Video

    private var editor: Editor? {
        model.editor?.video == video.id ? model.editor : nil
    }

    var body: some View {
        Group {
            if let problem = editor?.problem {
                ContentUnavailableView(
                    "Couldn’t open the video", systemImage: "exclamationmark.triangle", description: Text(problem))
            } else if let editor, let session = editor.session, let preview = editor.preview {
                OpenVideo(video: video, editor: editor, session: session, preview: preview)
                    .opacity(editor.isReady ? 1 : 0)
            } else {
                Color.clear
            }
        }
        .navigationTitle(video.name)
        .toolbar {
            BackToVideos()
            ToolbarItemGroup {
                Button("Earlier versions", systemImage: "clock.arrow.circlepath") { showsVersions.toggle() }
                    .help("Earlier versions")
                    .popover(isPresented: $showsVersions, arrowEdge: .bottom) {
                        EarlierVersions(versions: video.earlierVersions, goBack: goBack)
                    }
                Button("Video details", systemImage: "info.circle") { showsDetails = true }
                    .help("Video details")
                Button("Save as MP4…", systemImage: "square.and.arrow.down") { Task { await save() } }
                    .help("Save as MP4…")
                if video.owner != .other {
                    let title = video.status == .posted ? "YouTube details…" : "Post to YouTube…"
                    Button(title, systemImage: "paperplane") { model.page = .form(video.id) }.help(title)
                }
            }
        }
        .sheet(isPresented: $showsDetails) { VideoDetails(video: video) }
        .alert("Couldn’t go back to this version", because: $failure)
        .alert("Couldn’t add the video to the save queue", because: $notStarted)
        .alert(
            (editor?.notAdded ?? []).map { "Couldn’t add “\($0.file)”" }.joined(separator: "\n"),
            isPresented: Binding { editor?.notAdded.isEmpty == false } set: { if !$0 { editor?.notAdded = [] } }
        ) {
        } message: {
            Text((editor?.notAdded ?? []).map(\.reason).joined(separator: "\n"))
        }
        .task(id: model.library.currentFolder(video.id)) {
            guard let folder = model.library.currentFolder(video.id) else { return }
            if editor == nil {
                model.editor?.close()
                model.editor = Editor(video: video.id, model: model)
            }
            await editor?.open(folder)
        }
        .onDisappear {
            guard let editor else { return }
            editor.close()
            model.editor = nil
        }
    }

    private func goBack(to number: Int) {
        showsVersions = false
        do { try model.library.goBack(video.id, to: number) } catch { failure = error.localizedDescription }
    }

    private func save() async {
        guard let place = await Outside.choosePlace(name: video.savedName, folder: model.line.lastFolder) else { return }
        do { try model.line.save(video.id, to: place) } catch { notStarted = error.localizedDescription }
    }
}

private struct OpenVideo: View {
    @FocusState private var hasKeys: Bool
    let video: Video
    let editor: Editor
    let session: EditSession
    let preview: Preview

    var body: some View {
        GeometryReader { place in
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        picture
                            .padding([.horizontal, .top], 16)
                            .padding(.bottom, 4)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            // The frame of a thing on top can be much larger than the picture.
                            .clipped()
                            .contentShape(.rect)
                            .onTapGesture { session.selection = nil }
                        if let problem = preview.soundProblem {
                            Label(
                                "The preview will play without sound because Nitrate couldn’t read a sound file. \(problem)",
                                systemImage: "speaker.slash.fill"
                            )
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                            .padding(.horizontal, 16)
                        }
                        PlayBar(editor: editor, preview: preview)
                    }
                    .contentShape(.rect)
                    .simultaneousGesture(takeKeys)
                    // Not around the side panel, since a view gets the keys of the fields in it too.
                    .focusable()
                    .focusEffectDisabled()
                    .focused($hasKeys)
                    .onKeyPress(.space) {
                        preview.playing ? preview.pause() : preview.play()
                        return .handled
                    }
                    .onKeyPress(keys: [.leftArrow, .rightArrow], phases: [.down, .repeat]) { press in
                        preview.step(press.key == .leftArrow ? -1 : 1)
                        return .handled
                    }
                    // What Backspace sends on a Mac. `.delete` is another character.
                    .onKeyPress("\u{7F}") { removeSelection() ? .handled : .ignored }
                    Divider()
                    VStack(spacing: 0) {
                        SidePanel(session: session, preview: preview).frame(maxHeight: .infinity)
                        VideoJobs(video: video, tallest: place.size.height * 0.28)
                    }
                    .frame(width: 260)
                    .contentShape(.rect)
                    .gesture(takeKeys)
                }
                Divider()
                TimelineView(
                    editor: editor, session: session, preview: editor.leaving ?? preview, tallest: place.size.height * 0.45
                )
                // Also after a drag, which is no tap.
                .simultaneousGesture(DragGesture(minimumDistance: 0).onEnded { _ in hasKeys = true })
            }
        }
        .background {
            Group {
                // Plus is on the key of the equals sign on many keyboards.
                Button("Zoom In") { editor.zoomIn() }.keyboardShortcut("=")
                Button("Zoom In") { editor.zoomIn() }.keyboardShortcut("+")
                Button("Zoom Out") { editor.zoomOut() }.keyboardShortcut("-")
            }
            .hidden()
        }
        .onAppear { hasKeys = true }
    }

    /// A click beside a field takes the keys back from it.
    private var takeKeys: some Gesture {
        TapGesture().onEnded { hasKeys = true }
    }

    private func removeSelection() -> Bool {
        guard let selection = session.selection else { return false }
        return (try? session.change { try $0.remove(selection) }) != nil
    }

    private var picture: some View {
        GeometryReader { place in
            ZStack {
                ZStack {
                    ForEach([preview, editor.leaving].compactMap(\.self), id: \.view) { PreviewScreen(preview: $0) }
                    Failures(preview: preview)
                }
                .contentShape(.rect)
                // It can also be held where it is outside the picture.
                TopFrame(session: session, preview: preview, scale: place.size.width / Double(preview.contents.width))
            }
            .onTapGesture { point in
                guard CGRect(origin: .zero, size: place.size).contains(point) else { return }
                let scale = Double(preview.contents.width) / place.size.width
                Task { await editor.click(at: CGPoint(x: point.x * scale, y: point.y * scale)) }
            }
        }
        .aspectRatio(Double(preview.contents.width) / Double(preview.contents.height), contentMode: .fit)
    }
}

/// The picture of a preview.
struct PreviewScreen: NSViewRepresentable {
    let preview: Preview

    func makeNSView(context: Context) -> PreviewView { preview.view }
    func updateNSView(_ view: PreviewView, context: Context) {}
}

/// Says what is missing in the picture at this moment, in its place.
private struct Failures: View {
    let preview: Preview

    var body: some View {
        if !preview.failures.isEmpty {
            Moment(preview: preview) { time in
                let scene = preview.times.scenes(at: time).last { preview.failures[$0.id] != nil }
                VStack(spacing: 8) {
                    if let scene, let message = preview.failures[scene.id] {
                        card("Couldn’t show “\(name(of: scene.id))”", message)
                    }
                    if let message = preview.failures[Stage.ownPage] {
                        card("Couldn’t show the clips, pictures and text on top", message)
                    }
                    if let message = preview.failures[Stage.captionsPage] {
                        card("Couldn’t show the captions", message)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: scene == nil ? .bottom : .center)
            }
        }
    }

    private func name(of scene: String) -> String {
        preview.contents.scenes.first { $0.id == scene }?.name ?? ""
    }

    private func card(_ title: String, _ message: String) -> some View {
        VStack(spacing: 4) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
            Text(title).font(.headline)
            Text(message).font(.callout).foregroundStyle(.secondary).lineLimit(4).help(message)
        }
        .multilineTextAlignment(.center)
        .padding(10)
        .background(.regularMaterial, in: .rect(cornerRadius: 10))
    }
}

/// Redraws what depends on the present moment, and only that, while the video plays.
struct Moment<Content: View>: View {
    let preview: Preview
    @ViewBuilder let content: (Double) -> Content

    var body: some View {
        SwiftUI.TimelineView(.animation(minimumInterval: 1 / 30, paused: !preview.playing)) { _ in content(preview.time) }
    }
}

private struct PlayBar: View {
    @Bindable var editor: Editor
    let preview: Preview

    var body: some View {
        HStack {
            Moment(preview: preview) { time in
                Text("\(time.onClock)\(Text(" / \(preview.times.length.onClock)").foregroundStyle(.secondary))")
            }
            .font(.callout.monospacedDigit())
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(preview.playing ? "Pause" : "Play", systemImage: preview.playing ? "pause.fill" : "play.fill") {
                preview.playing ? preview.pause() : preview.play()
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .font(.title2)
            .frame(width: 32, height: 32)
            .help(preview.playing ? "Pause" : "Play")
            Picker("Preview resolution", selection: $editor.resolution) {
                Text("Full").tag(Resolution.full)
                Text("Half").tag(Resolution.half)
                Text("Quarter").tag(Resolution.quarter)
            }
            .labelsHidden()
            .fixedSize()
            .help("A lower resolution can help complex scenes play more smoothly. Videos are always saved at full quality.")
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }
}

extension Double {
    /// Minutes, seconds and hundredths, such as 1:05.20.
    var onClock: String {
        let hundredths = Int((self * 100 + 0.05).rounded(.down))
        return "\(hundredths / 6000):" + String(format: "%05.2f", Double(hundredths % 6000) / 100)
    }
}
