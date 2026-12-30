import SwiftUI

/// The page of the styles, where they are added, changed and removed.
struct StyleList: View {
    @Environment(AppModel.self) private var model
    @Local private var editing: Editing?
    @Local private var removal: Style?
    @Local private var failure: String?

    private struct Editing: Identifiable {
        let id = UUID()
        /// Nothing for a new one.
        var style: Style?
    }

    var body: some View {
        List(model.styles.list) { style in
            Row(name: style.name, open: { editing = Editing(style: style) }) {
                SmallPicture(file: model.styles.picture(style))
                VStack(alignment: .leading, spacing: 3) {
                    Text(style.name).font(.headline)
                    Text(style.line).foregroundStyle(.secondary)
                }
                Spacer()
            } menu: {
                Button("Edit…") { editing = Editing(style: style) }
                Divider()
                Button("Remove…", role: .destructive) { removal = style }
            }
        }
        .overlay {
            if model.styles.list.isEmpty { empty }
        }
        .toolbar {
            Button("Add style", systemImage: "plus") { editing = Editing() }
        }
        .sheet(item: $editing) { StyleEditor(style: $0.style, picture: $0.style.flatMap(model.styles.picture)) }
        .alert(
            "Remove “\(removal?.name ?? "")”?",
            isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }), presenting: removal
        ) { style in
            Button("Remove", role: .destructive) {
                do { try model.styles.remove(style.id) } catch { failure = error.localizedDescription }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Videos that use this style will keep it as it is now.")
        }
        .alert("Couldn’t save your styles", because: $failure)
    }

    private var empty: some View {
        ContentUnavailableView {
            Label("No styles yet", systemImage: "paintpalette")
        } description: {
            Text("Click Add style to give a look a name and describe it for your agent. You can include a picture, too.")
        } actions: {
            Button("Add style") { editing = Editing() }.buttonStyle(.borderedProminent)
        }
    }
}

/// The fields of a style, or of a new one.
private struct StyleEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Local private var name: String
    @Local private var line: String
    @Local private var picture: URL?
    @Local private var problem: Styles.Problem?
    @Local private var failure: String?
    private let style: Style?

    init(style: Style?, picture: URL?) {
        self.style = style
        _name = Local(initialValue: style?.name ?? "")
        _line = Local(initialValue: style?.line ?? "")
        _picture = Local(initialValue: picture)
    }

    var body: some View {
        SwiftUI.Form {
            Section {
                TextField("Name", text: $name, prompt: Text("Paper collage"))
                shown(.noName, .taken)
                TextField("Description", text: $line, prompt: Text("Describe the look in one sentence."), axis: .vertical)
                shown(.noLine)
                HStack {
                    Text("Picture (optional)")
                    Spacer()
                    if let picture {
                        SmallPicture(file: picture)
                        Button("Remove picture", systemImage: "xmark") { self.picture = nil }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                            .help("Remove picture")
                    }
                    Button("Choose picture…") { Task { await choosePicture() } }
                }
                shown(.notAPicture)
            } header: {
                Text(style == nil ? "New style" : "Edit style")
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: 520)
        .onSubmit(save)
        .onChange(of: [name, line]) { problem = nil }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("Save", action: save) }
        }
        .alert("Couldn’t save your styles", because: $failure)
    }

    @ViewBuilder private func shown(_ problems: Styles.Problem...) -> some View {
        if let problem, problems.contains(problem) {
            Label(problem.localizedDescription, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
    }

    private func choosePicture() async {
        guard let file = await Outside.choosePicture() else { return }
        if SmallPicture.read(file) == nil {
            problem = .notAPicture
        } else {
            problem = nil
            picture = file
        }
    }

    private func save() {
        do {
            if let style {
                try model.styles.change(style.id, name: name, line: line, picture: picture)
            } else {
                try model.styles.add(name: name, line: line, picture: picture)
            }
            dismiss()
        } catch let problem as Styles.Problem {
            self.problem = problem
        } catch {
            failure = error.localizedDescription
        }
    }
}
