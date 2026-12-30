import SwiftUI

/// What can be changed about the selected thing.
struct SidePanel: View {
    let session: EditSession
    let times: Times

    var body: some View {
        if case .scene(let id) = session.selection, let scene = session.contents.scenes.first(where: { $0.id == id }) {
            SceneFields(session: session, scene: scene, placed: times.scenes.first { $0.id == id }).id(id)
        } else {
            Color.clear
        }
    }
}

private struct SceneFields: View {
    let session: EditSession
    let scene: SceneItem
    let placed: Placed?

    private var isOnlyScene: Bool { session.contents.scenes.count == 1 }
    private var isOwnClip: Bool { scene.clip != nil }

    var body: some View {
        Form {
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
                    Text(isOwnClip ? "Your clip" : "Scene").font(.callout).foregroundStyle(.secondary)
                    Text(scene.name).font(.headline).lineLimit(2).help(scene.name)
                }
            }
            Section {
                Button(isOwnClip ? "Remove clip" : "Remove scene", role: .destructive) {
                    try? session.change { try $0.removeScene(scene.id) }
                }
                .disabled(isOnlyScene)
            } footer: {
                if isOnlyScene { Text("This is the only scene. A video needs at least one.") }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }
}

/// A time in seconds. The edit is made while the user types, and all that is typed until the field is left or Return is
/// pressed is one step to undo. The field then shows what the edit made of it.
struct SecondsField: View {
    @FocusState private var isTyping: Bool
    let title: String
    let seconds: Double
    let session: EditSession
    let edit: (inout Contents, Double) throws -> Void

    init(
        _ title: String, _ seconds: Double, in session: EditSession, edit: @escaping (inout Contents, Double) throws -> Void
    ) {
        (self.title, self.seconds, self.session, self.edit) = (title, seconds, session, edit)
    }

    private var typed: Binding<Double> {
        Binding(get: { seconds }, set: { new in try? session.change(group: title) { try edit(&$0, new) } })
    }

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                TextField(title, value: typed, format: .seconds)
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .focused($isTyping)
                    .onSubmit { session.endGroup() }
                Text("s")
            }
        }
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
