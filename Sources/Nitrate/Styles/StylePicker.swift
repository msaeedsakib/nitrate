import SwiftUI

/// One style: picked from the list, or typed. Empty when the agent chooses.
struct StylePicker: View {
    @Environment(AppModel.self) private var model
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
                style = text.isBlank ? nil : model.styles.choice(for: text)
            })
    }

    var body: some View {
        StyleField(text: text, hint: "Choose a style, describe one or leave it to your agent.") {
            typed = nil
        } choose: {
            typed = nil
            style = $0
        }
    }
}

/// Any number of styles, each picked from the list, or typed.
struct StylesPicker: View {
    @Environment(AppModel.self) private var model
    @Binding var styles: [StyleChoice]
    /// What stands in the field and is not one of the styles yet.
    @Binding var typed: String

    var body: some View {
        StyleField(text: $typed, hint: "Choose one or more styles, describe a look or leave it to your agent.") {
            styles = model.styles.adding(typed, to: styles)
            typed = ""
        } choose: { choice in
            styles = choice.map { model.styles.adding(model.styles.resolve($0).name, to: styles) } ?? []
        }
        ForEach(styles, id: \.self) { choice in
            let style = model.styles.resolve(choice)
            let remove = "Remove “\(style.name)” from this channel’s styles"
            HStack {
                SmallPicture(file: model.styles.picture(style), width: 48)
                Text(style.name)
                Spacer()
                Button(remove, systemImage: "xmark") { styles.removeAll { $0 == choice } }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help(remove)
            }
        }
    }
}

private struct StyleField: View {
    @Environment(AppModel.self) private var model
    @FocusState private var isTyping: Bool
    @Binding var text: String
    let hint: String
    /// Called when the user is done typing.
    let entered: () -> Void
    /// Called with nothing when the agent is to choose.
    let choose: (StyleChoice?) -> Void

    var body: some View {
        LabeledContent("Style") {
            HStack(spacing: 6) {
                TextField("Style", text: $text, prompt: Text(hint))
                    .labelsHidden()
                    .focused($isTyping)
                    .onSubmit(entered)
                    .onChange(of: isTyping) { if !isTyping { entered() } }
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
}
