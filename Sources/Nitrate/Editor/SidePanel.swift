import SwiftUI

/// What can be changed about the selected thing, or about the whole video while nothing is selected.
struct SidePanel: View {
    /// The name of the control the user is typing in.
    @FocusState private var typing: String?
    /// The controls that a page has, once they are known.
    @Local private var read: (place: ControlPlace, controls: Result<[Control], any Error>)?
    let session: EditSession
    let preview: Preview

    /// The page whose controls are shown with the selected thing.
    private struct Source: Hashable {
        let preview: PreviewView
        let place: ControlPlace?
    }

    private var place: ControlPlace? {
        switch session.selection {
        case nil: .video
        case .scene(let id): .scene(id)
        case .caption: .captions
        case .sound, .top: nil
        }
    }

    private var controls: Result<[Control], any Error>? {
        if place == .video { return .success(session.contents.controls) }
        return read?.place == place ? read?.controls : nil
    }

    /// The control that was clicked in the picture, as soon as its field is there.
    private var clicked: String? {
        guard let name = session.control, case .success(let controls) = controls else { return nil }
        return controls.contains { $0.name == name } ? name : nil
    }

    var body: some View {
        SwiftUI.Form {
            switch session.selection {
            case nil:
                controls("Video", none: "There are no controls for the whole video. Select something in the preview or timeline to change it.")
            case .scene(let id):
                if let scene = session.contents.scenes.first(where: { $0.id == id }) {
                    SceneTimes(session: session, scene: scene, placed: preview.times.scenes.first { $0.id == id })
                    if scene.clip == nil {
                        controls("Scene controls", none: "Your agent didn’t add any controls to this scene. You can ask it to add the ones you need.")
                    }
                    SceneRemoval(session: session, scene: scene)
                }
            case .caption(let id):
                if let caption = session.contents.captions.first(where: { $0.id == id }) {
                    CaptionFields(session: session, caption: caption, preview: preview)
                    controls("Caption style")
                }
            case .sound(let id):
                if let sound = session.contents.sounds.first(where: { $0.id == id }) {
                    SoundFields(session: session, sound: sound, preview: preview)
                }
            case .top(let id):
                if let thing = session.contents.top.first(where: { $0.id == id }) {
                    TopFields(session: session, thing: thing, preview: preview)
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .id(session.selection)
        // The field is there only after this change.
        .onChange(of: clicked) { if let clicked { Task { typing = clicked } } }
        .task(id: Source(preview: preview.view, place: place)) { await readControls() }
    }

    private func readControls() async {
        guard let place, place != .video else { return }
        let controls: Result<[Control], any Error>
        do {
            let scene: String? = if case .scene(let id) = place { id } else { nil }
            controls = .success(try await preview.controls(of: scene))
        } catch {
            controls = .failure(error)
        }
        if !Task.isCancelled { read = (place, controls) }
    }

    @ViewBuilder private func controls(_ title: String, none: String? = nil) -> some View {
        switch controls {
        case .success(let controls) where controls.isEmpty:
            if let none { Section(title) { Text(none).foregroundStyle(.secondary) } }
        case .success(let controls):
            if let place {
                Section(title) { ControlFields(controls: controls, place: place, session: session, typing: $typing) }
            }
        case .failure(let error):
            Section(title) {
                Label("Couldn’t read the controls", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(error.localizedDescription).font(.callout).foregroundStyle(.secondary)
            }
        case nil: EmptyView()
        }
    }
}

private struct SceneTimes: View {
    let session: EditSession
    let scene: SceneItem
    let placed: Placed?

    var body: some View {
        Section {
            LabeledContent("Length") {
                Text("\((placed.map { $0.end - $0.start } ?? 0).inSeconds) s").monospacedDigit()
            }
            SecondsField("Trim from start", scene.cutStart, in: session) {
                try $0.cutScene(scene.id, start: $1, end: scene.cutEnd)
            }
            SecondsField("Trim from end", scene.cutEnd, in: session) {
                try $0.cutScene(scene.id, start: scene.cutStart, end: $1)
            }
            if scene.clip != nil {
                VolumeField(volume: scene.volume, session: session) { $0.setVolume($1, of: .scene(scene.id)) }
            }
        } header: {
            VStack(alignment: .leading, spacing: 2) {
                Text(scene.clip == nil ? "Scene" : "Your clip").font(.callout).foregroundStyle(.secondary)
                Text(scene.name).font(.headline).lineLimit(2).help(scene.name)
            }
        }
    }
}

private struct SceneRemoval: View {
    let session: EditSession
    let scene: SceneItem

    private var isOnlyScene: Bool { session.contents.scenes.count == 1 }

    var body: some View {
        Section {
            RemovalButton(scene.clip == nil ? "Remove scene" : "Remove clip", of: .scene(scene.id), in: session)
                .disabled(isOnlyScene)
        } footer: {
            if isOnlyScene { Text("This is the only scene. A video needs at least one.") }
        }
    }
}

private struct CaptionFields: View {
    let session: EditSession
    let caption: Caption
    let preview: Preview

    var body: some View {
        let part = Selection.caption(caption.id)
        let span = session.contents.span(of: part, preview.times)
        Section {
            WordsField(session: session, part: part)
            SecondsField("From", span.start, in: session) { $0.pull(part, start: $1, lengths: [:]) }
            SecondsField("To", span.end, in: session) { $0.pull(part, end: $1, lengths: [:]) }
            BelongsPicker(session: session, part: part, scene: caption.scene)
        } header: {
            Text("Caption").font(.callout).foregroundStyle(.secondary)
        }
        Section { RemovalButton("Remove caption", of: part, in: session) }
    }
}

private struct SoundFields: View {
    let session: EditSession
    let sound: Sound
    let preview: Preview

    var body: some View {
        let part = Selection.sound(sound.id)
        let lengths = preview.lengths(for: part)
        Section {
            VolumeField(volume: sound.volume, session: session) { $0.setVolume($1, of: part) }
            SecondsField("Start at", session.contents.span(of: part, preview.times).start, in: session) {
                $0.place(part, at: $1)
            }
            SecondsField("Trim from start", sound.cutStart, in: session) {
                $0.cutStart(of: part, $1, lengths: lengths)
            }
            SecondsField("Trim from end", sound.cutEnd, in: session) { $0.cutSound(sound.id, end: $1, lengths: lengths) }
            BelongsPicker(session: session, part: part, scene: sound.scene)
        } header: {
            VStack(alignment: .leading, spacing: 2) {
                Text("Sound").font(.callout).foregroundStyle(.secondary)
                Text(sound.name).font(.headline).lineLimit(2).help(sound.name)
            }
        }
        Section { RemovalButton("Remove sound", of: part, in: session) }
    }
}

/// The words of a caption or of an own text. They have the focus when it was just added.
struct WordsField: View {
    @FocusState private var isTyping: Bool
    let session: EditSession
    let part: Selection

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Text")
            TextField(
                "Text", text: Binding { session.contents.words(of: part) ?? "" } set: { session.type($0, into: part) },
                axis: .vertical
            )
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .lineLimit(1...5)
            .focused($isTyping)
            .onSubmit { session.endWords() }
            .onChange(of: isTyping) { if !isTyping { session.endWords() } }
        }
        // The click that added it gives the keys to the editor first.
        .onAppear { if session.isJustAdded { Task { isTyping = true } } }
    }
}

/// Whether something belongs to the scene it starts in or to the whole video.
struct BelongsPicker: View {
    let session: EditSession
    let part: Selection
    let scene: String?

    private var belongsToVideo: Binding<Bool> {
        Binding { scene == nil } set: { new in
            session.change { new ? $0.belongToVideo(part) : $0.belongToScene(part) }
        }
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            Text("Belongs to").frame(maxWidth: .infinity, alignment: .leading)
            Picker("Belongs to", selection: belongsToVideo) {
                Text("Scene (moves with it)").tag(false)
                Text("Video (stays at this time)").tag(true)
            }
            .labelsHidden()
            .fixedSize()
        }
    }
}

/// From 0 to 200%.
struct VolumeField: View {
    let volume: Double
    let session: EditSession
    let edit: (inout Contents, Double) -> Void

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 4) {
                Text("Volume")
                NumberField("Volume", volume * 100, format: .number.precision(.fractionLength(0)), in: session) {
                    edit(&$0, $1 / 100)
                }
                Text("%").foregroundStyle(.secondary)
            }
            Slider(value: Binding { volume } set: { new in
                session.change(group: "Volume") { edit(&$0, (new * 100).rounded() / 100) }
            }, in: 0...2) {
                Text("Volume")
            } onEditingChanged: { isDragged in
                if !isDragged { session.endGroup() }
            }
            .labelsHidden()
            .controlSize(.small)
        }
    }
}

struct RemovalButton: View {
    let title: String
    let part: Selection
    let session: EditSession

    init(_ title: String, of part: Selection, in session: EditSession) {
        (self.title, self.part, self.session) = (title, part, session)
    }

    var body: some View {
        Button(title, role: .destructive) { try? session.change { try $0.remove(part) } }
    }
}

/// A time in seconds.
struct SecondsField: View {
    let title: String
    let seconds: Double
    let session: EditSession
    let edit: (inout Contents, Double) throws -> Void

    init(
        _ title: String, _ seconds: Double, in session: EditSession, edit: @escaping (inout Contents, Double) throws -> Void
    ) {
        (self.title, self.seconds, self.session, self.edit) = (title, seconds, session, edit)
    }

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                NumberField(title, seconds, format: .seconds, in: session, edit: edit)
                Text("s")
            }
        }
    }
}

/// A number alone. The edit is made while the user types, and all that is typed until the field is left or Return is
/// pressed is one step to undo. The field then shows what the edit made of it.
struct NumberField: View {
    @FocusState private var isTyping: Bool
    let title: String
    let number: Double
    let format: FloatingPointFormatStyle<Double>
    let session: EditSession
    let edit: (inout Contents, Double) throws -> Void

    init(
        _ title: String, _ number: Double, format: FloatingPointFormatStyle<Double>, in session: EditSession,
        edit: @escaping (inout Contents, Double) throws -> Void
    ) {
        (self.title, self.number, self.format, self.session, self.edit) = (title, number, format, session, edit)
    }

    private var typed: Binding<Double> {
        Binding(get: { number }, set: { new in try? session.change(group: title) { try edit(&$0, new) } })
    }

    var body: some View {
        TextField(title, value: typed, format: format)
            .labelsHidden()
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
            .focused($isTyping)
            .onSubmit { session.endGroup() }
            .onChange(of: isTyping) { if !isTyping { session.endGroup() } }
    }
}

extension FormatStyle where Self == FloatingPointFormatStyle<Double> {
    /// To hundredths.
    fileprivate static var seconds: Self { .number.precision(.fractionLength(0...2)) }
}

extension Double {
    fileprivate var inSeconds: String { formatted(.seconds) }
}
