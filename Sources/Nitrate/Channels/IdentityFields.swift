import SwiftUI

/// The fields of a channel's identity, which are saved with a button. They follow what the agent changes, except for a field
/// the user has edited.
struct IdentityFields: View {
    @Environment(AppModel.self) private var model
    @Local private var identity: Identity
    /// What stands in the field for styles and is not one of them yet.
    @Local private var typedStyle = ""
    @Local private var pictureProblem: String?
    @Local private var failure: String?
    let channel: Channel

    init(channel: Channel) {
        self.channel = channel
        _identity = Local(initialValue: channel.identity ?? Identity())
    }

    var body: some View {
        SwiftUI.Form {
            Section("About") {
                LongText(
                    label: "About", hint: "What’s this channel about? A sentence or two is enough.", text: $identity.about,
                    height: 56)
            }
            Section {
                StylesPicker(styles: $identity.styles, typed: $typedStyle)
            }
            Section {
                TextField("Vibe", text: $identity.vibe, prompt: Text("How should the videos feel?"))
                Picker(selection: $identity.language) {
                    ForEach(Language.all) { Text($0.name) }
                } label: {
                    Text("Language")
                    Text("For captions, voice-overs, titles and descriptions.")
                }
                VoicePicker(voice: $identity.voice)
                Picker("Usual kind", selection: $identity.usualKind) {
                    Text("Ask me each time").tag(Kind?.none)
                    ForEach([Kind.short, .normal], id: \.self) { Text($0.title).tag(Kind?.some($0)) }
                }
            }
            Section {
                LongText(
                    label: "Anything else", hint: "What should your agent always do or avoid?", text: $identity.anythingElse,
                    height: 72)
                ForEach(identity.pictures, id: \.self) { picture in
                    let file = model.channels.identityPicture(picture)
                    HStack {
                        SmallPicture(file: file, symbol: "photo", width: 48)
                        Text(file.lastPathComponent).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button("Remove picture", systemImage: "xmark") { identity.pictures.removeAll { $0 == picture } }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                            .help("Remove picture")
                    }
                }
                if let pictureProblem {
                    Label(pictureProblem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                LabeledContent {
                    Button("Add pictures…") { Task { await addPictures() } }
                } label: {
                    Text("Nitrate copies these pictures for your agent to use.").foregroundStyle(.secondary)
                }
            } header: {
                Text("Anything else")
            }
        }
        .formStyle(.grouped)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack {
                if identity.about.isBlank {
                    Text(IdentityProblem.noAbout.localizedDescription).foregroundStyle(.secondary)
                }
                Spacer()
                Button(channel.identity == nil ? "Skip" : "Cancel", role: .cancel) { model.identityIsOpen = false }
                    .controlSize(.large)
                Button("Save", action: save)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(identity.about.isBlank)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(.bar)
        }
        .onChange(of: channel.identity) { before, now in
            identity.follow(from: before ?? Identity(), to: now ?? Identity())
        }
        .alert("Couldn’t save the channel identity", because: $failure)
    }

    private func addPictures() async {
        let files = await Outside.chooseFiles([.image])
        let readable = files.filter { SmallPicture.read($0) != nil }
        pictureProblem = readable.count < files.count ? Styles.Problem.notAPicture.localizedDescription : nil
        identity.pictures += readable.map(\.path).filter { !identity.pictures.contains($0) }
    }

    private func save() {
        // A click on the button leaves the field for styles as it is.
        identity.styles = model.styles.adding(typedStyle, to: identity.styles)
        typedStyle = ""
        do {
            try model.channels.setIdentity(identity, for: channel.id)
            model.identityIsOpen = false
        } catch {
            failure = error.localizedDescription
        }
    }
}

/// One of the user's or Google's voices, no voice, or the agent's choice. Without a key only the last two can be picked.
private struct VoicePicker: View {
    @Environment(AppModel.self) private var model
    @Local private var voices: [Voice]?
    @Local private var failure: String?
    @Binding var voice: VoiceChoice?

    var body: some View {
        Picker(selection: $voice) {
            Text("Let my agent choose").tag(VoiceChoice?.none)
            Text("No voice").tag(VoiceChoice?.some(.noVoice))
            // The present one can always be seen, also when the list cannot be read or no longer has it.
            if case .voice(let id, let name) = voice, voices?.contains(where: { $0.id == id }) != true {
                Text(name).tag(voice)
            }
            if let voices {
                let own = voices.filter(\.own)
                if !own.isEmpty { Section("Your voices") { options(own) } }
                Section("Google voices") { options(voices.filter { !$0.own }) }
            }
        } label: {
            Text("Voice")
            if let note { Text(note) }
        }
        .task(id: model.models.ending) { await load() }
    }

    private func options(_ voices: [Voice]) -> some View {
        ForEach(voices, id: \.id) { Text($0.name).tag(VoiceChoice?.some(choice($0))) }
    }

    /// The picked one is the one with its ID, also when it got another name at Google.
    private func choice(_ listed: Voice) -> VoiceChoice {
        if let voice, case .voice(listed.id, _) = voice { voice } else { .voice(id: listed.id, name: listed.name) }
    }

    private var note: String? {
        if !model.models.hasKey {
            return "Add a Google AI Studio key in Settings to pick a voice. You can still choose No voice or let your agent choose."
        }
        if let failure { return "Couldn’t get the list of voices. \(failure)" }
        return voices == nil ? "Getting voices from Google" : nil
    }

    private func load() async {
        (voices, failure) = (nil, nil)
        guard model.models.hasKey else { return }
        do {
            voices = try await model.models.google.voices()
        } catch let problem as GoogleProblem {
            failure = problem.reason
        } catch {}
    }
}
