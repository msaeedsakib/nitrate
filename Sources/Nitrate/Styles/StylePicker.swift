import SwiftUI

/// One style: picked from the list, or typed. Empty when the agent chooses.
struct StylePicker: View {
    @Environment(AppModel.self) private var model
    @FocusState private var isTyping: Bool
    /// What stands in the field while it is typed in. Without it a name that is also the start of a longer one, such as
    /// "paper", would change under the user's hands.
    @Local private var typed: String?
    @Binding var style: StyleChoice?

    private var name: String {
        style.map { model.styles.resolve($0).name } ?? ""
    }

    private var text: Binding<String> {
        Binding(
            get: { typed ?? name },
            set: { text in
                guard text != typed ?? name else { return }
                typed = text
                let isEmpty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                style = isEmpty ? nil : model.styles.choice(for: text)
            })
    }

    var body: some View {
        LabeledContent("Style") {
            HStack(spacing: 6) {
                TextField("Style", text: text, prompt: Text("Choose a style, describe one or leave it to your agent."))
                    .labelsHidden()
                    .focused($isTyping)
                    .onSubmit { typed = nil }
                    .onChange(of: isTyping) { if !isTyping { typed = nil } }
                Menu("Show styles", systemImage: "chevron.up.chevron.down") {
                    Button("Let my agent choose") { choose(nil) }
                    Divider()
                    ForEach(model.styles.list) { style in
                        Button(style.name) { choose(.listed(style.id, last: style)) }
                    }
                }
                .labelStyle(.iconOnly)
                .menuStyle(.button)
                .buttonStyle(.borderless)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Show styles")
            }
        }
    }

    private func choose(_ choice: StyleChoice?) {
        typed = nil
        style = choice
    }
}
