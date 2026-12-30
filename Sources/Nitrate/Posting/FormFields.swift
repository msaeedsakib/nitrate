import SwiftUI

/// YouTube's settings of a video, as sections of a grouped form.
struct FormFields: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undo
    @Local private var showsMore = false
    /// What stands in the field for tags, with commas and spaces that the tags themselves do not have.
    @Local private var typedTags = ""
    /// The texts that are being written again.
    @Local private var writing: [WrittenField: Task<Void, Never>] = [:]
    /// Why a text could not be written again.
    @Local private var notWritten: [WrittenField: String] = [:]
    let video: Video
    /// Nothing while the video is not posted. Some fields are fixed once it is.
    let posted: PostedForm?
    /// What the fields show at this moment.
    let values: () -> FormValues
    let change: (_ change: (inout Form) -> Void) -> Void

    var body: some View {
        let now = values()
        Section {
            TextField("Title", text: field(\.title, \.title), prompt: Text("Give your video a title"), axis: .vertical)
                .labelsHidden()
        } header: {
            header(.title)
        } footer: {
            footer(.title, left: now.titleLeft, help: model.models.why(.writing))
        }
        // Not in a view that goes away while the user scrolls.
        .onDisappear {
            writing.values.forEach { $0.cancel() }
            undo?.removeAllActions(withTarget: model)
        }
        Section {
            LongText(
                label: "Description", hint: "Tell viewers about your video", text: field(\.description, \.description),
                height: 120)
        } header: {
            header(.description)
        } footer: {
            footer(.description, left: now.descriptionLeft)
        }
        Section {
            TextField("Tags", text: tags, prompt: Text("Separate tags with commas."), axis: .vertical).labelsHidden()
        } header: {
            header(.tags)
        } footer: {
            footer(
                .tags, left: now.tagsLeft,
                help: "YouTube counts the commas between tags and adds two characters for each tag that contains a space.")
        }
        ThumbnailFields(video: video, thumbnail: now.thumbnail, posted: posted) { path in change { $0.thumbnail = path } }
        Section {
            PlaylistsField(channel: video.owner.channel, chosen: now.playlists) { playlists in
                change { $0.choose(playlists, of: video.owner.channel) }
            }
            CategoryField(channel: video.owner.channel, category: field(\.category, \.category))
        }
        Section {
            Picker(selection: field(\.visibility, \.visibility)) {
                ForEach(Visibility.allCases, id: \.self) { Text($0.title) }
            } label: {
                Text("Visibility")
                Text(now.visibility.help)
            }
            if posted?.post?.everPublic == true {
                LabeledContent {
                    Text("Now")
                } label: {
                    Text("When")
                    Text("You can’t schedule a video that’s already been public.")
                }
            } else if now.visibility == .public {
                Picker(selection: isScheduled) {
                    Text("Now").tag(false)
                    Text("Schedule").tag(true)
                } label: {
                    Text("When")
                    if posted?.goesPublicNow == true {
                        Text("When you send your changes, this video will go public right away.")
                    }
                }
                .pickerStyle(.segmented)
                if let date = now.when.date {
                    DateFields(
                        date: Binding(
                            get: { values().when.date ?? date }, set: { date in change { $0.when = .at(date) } }),
                        isPosted: posted != nil)
                }
            } else {
                LabeledContent {
                    Text("Now")
                } label: {
                    Text("When")
                    Text("Choose Public to schedule a video. Choosing Unlisted or Private clears the date.")
                }
            }
        }
        Section("Audience") {
            Picker("Is this video made for kids?", selection: field(\.madeForKids, \.madeForKids)) {
                Text("Yes, it’s made for kids").tag(true)
                Text("No, it’s not made for kids").tag(false)
            }
            .pickerStyle(.radioGroup)
            Toggle(isOn: field(\.tellSubscribers, \.tellSubscribers)) {
                Text("Publish to Subscriptions feed and notify subscribers")
                if posted != nil {
                    Text("You can only choose whether to notify subscribers when you upload the video.")
                }
            }
            .disabled(posted != nil)
        }
        Section {
            if showsMore {
                Toggle(isOn: field(\.altered, \.altered)) {
                    Text("Altered content")
                    Text(
                        "Does the video show a realistic scene that didn’t happen, change footage of a real place or event, or make someone appear to say or do something they didn’t?"
                    )
                }
                Toggle(isOn: field(\.paidPromotion, \.paidPromotion)) {
                    Text("Paid promotion")
                    Text("Does this video include a paid product placement, sponsorship or endorsement?")
                }
                Toggle("Allow embedding", isOn: field(\.embedding, \.embedding))
                Picker("License", selection: field(\.licence, \.licence)) {
                    ForEach(Licence.allCases, id: \.self) { Text($0.title) }
                }
            }
            Button(showsMore ? "Show less" : "Show more", systemImage: showsMore ? "chevron.up" : "chevron.down") {
                showsMore.toggle()
            }
            .buttonStyle(.borderless)
        }
    }

    private func header(_ field: WrittenField) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(field.name)
            Spacer()
            Group {
                if writing[field] != nil {
                    Text(field.waiting).foregroundStyle(.secondary)
                } else {
                    let why = model.models.why(.writing)
                    Button(field.again, systemImage: "sparkles") { writing[field] = Task { await write(field) } }
                        .buttonStyle(.borderless)
                        .disabled(why != nil)
                        .help(
                            why
                                ?? "Google uses your request, the channel identity, the captions and four pictures from the video. You can undo the change."
                        )
                }
            }
            .font(.callout)
        }
    }

    private func footer(_ field: WrittenField, left: Int, help: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Left(count: left, help: help)
            if let reason = notWritten[field] {
                Label("\(field.failed) \(reason)", systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
        }
    }

    private func write(_ field: WrittenField) async {
        defer { writing[field] = nil }
        notWritten[field] = nil
        guard let name = model.models.model(for: .writing) else { return }
        do {
            let text = try await Writing.write(
                field, for: video, model.channels.identity(of: video.owner), with: name, by: model.models.google)
            try Task.checkCancellation()
            replace(field, with: text)
        } catch is CancellationError {
        } catch {
            notWritten[field] = error.localizedDescription
        }
    }

    /// One step to undo, among those of the fields.
    private func replace(_ field: WrittenField, with text: WrittenText) {
        let before = field.text(in: values())
        change(text.put)
        undo?.registerUndo(withTarget: model) { _ in replace(field, with: before) }
        undo?.setActionName(field.undone)
    }

    private func field<Value>(
        _ shown: KeyPath<FormValues, Value> & Sendable, _ set: WritableKeyPath<Form, Value?> & Sendable
    ) -> Binding<Value> {
        Binding(get: { values()[keyPath: shown] }, set: { value in change { $0[keyPath: set] = value } })
    }

    private var tags: Binding<String> {
        Binding(
            get: {
                let tags = values().tags
                return FormValues.tags(in: typedTags) == tags ? typedTags : tags.joined(separator: ", ")
            },
            set: { text in
                typedTags = text
                change { $0.tags = FormValues.tags(in: text) }
            })
    }

    /// It starts with the next full hour that is at least an hour away.
    private var isScheduled: Binding<Bool> {
        Binding(
            get: { values().when != .now },
            set: { isScheduled in
                let date = Calendar.current.nextDate(
                    after: .now.addingTimeInterval(3600), matching: DateComponents(minute: 0), matchingPolicy: .nextTime)
                change { $0.when = isScheduled ? date.map(When.at) : .now }
            })
    }
}

/// Says how many characters a field still takes.
private struct Left: View {
    let count: Int
    var help: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            if let help { Text(help) }
            Spacer(minLength: 0)
            Text(text).monospacedDigit().foregroundStyle(count < 0 ? .red : .secondary).fixedSize()
        }
        .font(.callout)
        .foregroundStyle(.secondary)
    }

    private var text: String {
        switch count {
        case 1: "1 character left"
        case 0...: "\(count.formatted()) characters left"
        case -1: "1 character over the limit"
        default: "\((-count).formatted()) characters over the limit"
        }
    }
}

private struct DateFields: View {
    @Binding var date: Date
    let isPosted: Bool

    var body: some View {
        // A date that has passed since it was chosen stays as it is until another is picked.
        let offered = min(date, .now)...
        DatePicker("Date", selection: $date, in: offered, displayedComponents: .date)
        DatePicker(selection: $date, in: offered, displayedComponents: .hourAndMinute) {
            Text("Time")
            if let zone = TimeZone.current.localizedName(for: .generic, locale: Locale(identifier: "en")) {
                Text("Times are in \(zone).")
            }
        }
        if !isPosted {
            Text(
                "Only you can see the video until it goes public. If the upload finishes after that time, it goes public as soon as it’s up."
            )
            .font(.callout)
            .foregroundStyle(.secondary)
        }
    }
}

extension WrittenField {
    fileprivate var name: String {
        switch self {
        case .title: "Title"
        case .description: "Description"
        case .tags: "Tags"
        }
    }

    fileprivate var again: String {
        switch self {
        case .title: "Write title again"
        case .description: "Write description again"
        case .tags: "Write tags again"
        }
    }

    fileprivate var waiting: String {
        switch self {
        case .title: "Writing a new title"
        case .description: "Writing a new description"
        case .tags: "Writing new tags"
        }
    }

    fileprivate var failed: String {
        switch self {
        case .title: "Couldn’t write a new title."
        case .description: "Couldn’t write a new description."
        case .tags: "Couldn’t write new tags."
        }
    }

    /// The Edit menu puts "Undo" before it.
    fileprivate var undone: String { "Rewrite \(name)" }
}

extension Visibility {
    var title: String {
        switch self {
        case .public: "Public"
        case .unlisted: "Unlisted"
        case .private: "Private"
        }
    }

    fileprivate var help: String {
        switch self {
        case .public: "Anyone can find and watch this video."
        case .unlisted: "Anyone with the link can watch this video."
        case .private: "Only you and people you choose can watch this video."
        }
    }
}

extension Licence {
    fileprivate var title: String {
        switch self {
        case .youtube: "Standard YouTube license"
        case .creativeCommon: "Creative Commons - Attribution"
        }
    }
}
