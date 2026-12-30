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
        Form {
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
            case .caption:
                controls("Caption style")
            case .sound, .top:
                EmptyView()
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
            Button(scene.clip == nil ? "Remove scene" : "Remove clip", role: .destructive) {
                try? session.change { try $0.removeScene(scene.id) }
            }
            .disabled(isOnlyScene)
        } footer: {
            if isOnlyScene { Text("This is the only scene. A video needs at least one.") }
        }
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
