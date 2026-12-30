import SwiftUI

/// The window with everything the user sets for the whole app.
struct SettingsWindow: View {
    let model: AppModel

    var body: some View {
        ScrollViewReader { scroll in
            SwiftUI.Form {
                KeySection(models: model.models)
                ModelsSection(models: model.models)
                ClientSection(channels: model.channels).id("client")
            }
            .formStyle(.grouped)
            .onChange(of: model.clientAsked, initial: true) {
                if model.clientAsked > 0 { scroll.scrollTo("client", anchor: .top) }
            }
        }
        .frame(minWidth: 480, minHeight: 400)
        .navigationTitle("Settings")
    }
}

/// The Google AI Studio key. Only its last characters are ever shown.
private struct KeySection: View {
    @Local private var typed = ""
    @Local private var isReplacing = false
    @Local private var checking: Task<Void, Never>?
    /// Why the typed key was not kept, or the kept one not removed.
    @Local private var problem: String?
    let models: Models

    var body: some View {
        Section {
            if let ending = models.ending, !isReplacing {
                kept(ending)
            } else {
                entry
            }
            if let problem = problem ?? models.keychainProblem.map(Self.keychainText) { Warning(text: problem) }
        } header: {
            Text("Google AI Studio key")
        } footer: {
            if !models.hasKey {
                Text(
                    "With a key, your agent can make pictures, clips, music and voice-overs and write text for YouTube. You can make, edit and save videos without a key."
                )
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func kept(_ ending: String) -> some View {
        HStack(spacing: 12) {
            Group {
                switch models.keyState {
                case .works:
                    Label {
                        Text("Your key ending in \(ending) works.")
                    } icon: {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    }
                case .unchecked:
                    Warning(
                        text: "Nitrate couldn’t reach Google, so it saved your key ending in \(ending) without checking it.")
                case .refused(let reason):
                    Warning(text: "••••\(ending)\n\(reason)")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button("Replace key…") {
                problem = nil
                isReplacing = true
            }
            Button("Remove key") {
                do {
                    try models.removeKey()
                    problem = nil
                } catch {
                    problem = Self.keychainText(error.localizedDescription)
                }
            }
        }
    }

    @ViewBuilder private var entry: some View {
        SecureField("Google AI Studio key", text: $typed, prompt: Text("Enter your API key"))
            .labelsHidden()
            .disabled(checking != nil)
            .onSubmit(check)
        HStack {
            if checking != nil {
                Text("Checking your key").foregroundStyle(.secondary)
            } else {
                Button("Get a key from Google AI Studio") {
                    Outside.open(URL(string: "https://aistudio.google.com/apikey")!)
                }
                .buttonStyle(.link)
            }
            Spacer()
            if checking != nil || isReplacing { Button("Cancel", action: cancel) }
            Button("Check and save", action: check)
                .buttonStyle(.borderedProminent)
                .disabled(isEmpty || checking != nil)
        }
    }

    private var isEmpty: Bool { typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func check() {
        guard !isEmpty, checking == nil else { return }
        problem = nil
        checking = Task {
            do {
                try await models.enter(typed)
                typed = ""
                isReplacing = false
            } catch is CancellationError {
                return
            } catch let refusal as GoogleProblem {
                problem =
                    "Google didn’t accept this key. Nitrate didn’t save it or change any key you already had. \(refusal.reason)"
            } catch {
                problem = Self.keychainText(error.localizedDescription)
            }
            checking = nil
        }
    }

    /// Stops the check, or goes back to the key that is there.
    private func cancel() {
        problem = nil
        if let checking {
            checking.cancel()
            self.checking = nil
        } else {
            typed = ""
            isReplacing = false
        }
    }

    private static func keychainText(_ reason: String) -> String {
        "Nitrate couldn’t read or save your key in Keychain. \(reason)"
    }
}

private struct ModelsSection: View {
    let models: Models

    var body: some View {
        Section {
            ForEach(ModelKind.allCases, id: \.self) { ModelRow(models: models, kind: $0) }
            if models.hasKey, let failure = models.failure {
                Warning(
                    text: models.list == nil
                        ? failure
                        : "Nitrate couldn’t get the latest list of models from Google, so it’s showing the last list it saved. \(failure)"
                )
            }
        } header: {
            Text("Google models")
        } footer: {
            Text(
                models.hasKey
                    ? "Nitrate uses the newest model for each task until you choose one." : "This needs a Google AI Studio key."
            )
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct ModelRow: View {
    let models: Models
    let kind: ModelKind

    var body: some View {
        let list = models.list ?? []
        let used = models.model(for: kind)
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent(kind.title) {
                Menu(used ?? "") {
                    choices(list.filter(kind.includes))
                    Divider()
                    Menu("Show all models") { choices(list) }
                }
                .fixedSize()
            }
            .disabled(!models.hasKey || list.isEmpty)
            if models.hasKey, let note = note(used) {
                Text(note).font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private func choices(_ names: [String]) -> some View {
        ForEach(names, id: \.self) { name in
            Toggle(name, isOn: Binding(get: { name == models.model(for: kind) }, set: { _ in models.choose(name, for: kind) }))
        }
    }

    private func note(_ used: String?) -> String? {
        switch (models.gone(kind), used) {
        case (let old?, let new?): "Google no longer lists “\(old)”. Nitrate now uses “\(new)”."
        case (let old?, nil): "Google no longer lists “\(old)” and has no other model for this task."
        case (nil, nil) where models.list != nil:
            "Google has no stable model for this task. You can choose one from all models."
        default: nil
        }
    }
}

struct Warning: View {
    let text: String

    var body: some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
    }
}
