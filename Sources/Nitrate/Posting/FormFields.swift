import SwiftUI

/// YouTube's settings of a video, as sections of a grouped form.
struct FormFields: View {
    @Local private var showsMore = false
    /// What stands in the field for tags, with commas and spaces that the tags themselves do not have.
    @Local private var typedTags = ""
    /// What the fields show at this moment.
    let values: () -> FormValues
    let change: (_ change: (inout Form) -> Void) -> Void

    var body: some View {
        let now = values()
        Section {
            TextField("Title", text: field(\.title, \.title), prompt: Text("Give your video a title"), axis: .vertical)
                .labelsHidden()
        } header: {
            Text("Title")
        } footer: {
            Left(count: now.titleLeft)
        }
        Section {
            LongText(
                label: "Description", hint: "Tell viewers about your video", text: field(\.description, \.description),
                height: 120)
        } header: {
            Text("Description")
        } footer: {
            Left(count: now.descriptionLeft)
        }
        Section {
            TextField("Tags", text: tags, prompt: Text("Separate tags with commas."), axis: .vertical).labelsHidden()
        } header: {
            Text("Tags")
        } footer: {
            Left(
                count: now.tagsLeft,
                help: "YouTube counts the commas between tags and adds two characters for each tag that contains a space.")
        }
        Section {
            Picker(selection: field(\.visibility, \.visibility)) {
                ForEach(Visibility.allCases, id: \.self) { Text($0.title) }
            } label: {
                Text("Visibility")
                Text(now.visibility.help)
            }
            if now.visibility == .public {
                Picker("When", selection: isScheduled) {
                    Text("Now").tag(false)
                    Text("Schedule").tag(true)
                }
                .pickerStyle(.segmented)
                if let date = now.when.date {
                    DateFields(
                        date: Binding(
                            get: { values().when.date ?? date }, set: { date in change { $0.when = .at(date) } }))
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
            Toggle(
                "Publish to Subscriptions feed and notify subscribers", isOn: field(\.tellSubscribers, \.tellSubscribers))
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

    private func field<Value>(
        _ shown: KeyPath<FormValues, Value> & Sendable, _ set: WritableKeyPath<Form, Value?> & Sendable
    ) -> Binding<Value> {
        Binding(get: { values()[keyPath: shown] }, set: { value in change { $0[keyPath: set] = value } })
    }

    private var tags: Binding<String> {
        Binding(
            get: {
                let tags = values().tags
                return Self.tags(in: typedTags) == tags ? typedTags : tags.joined(separator: ", ")
            },
            set: { text in
                typedTags = text
                change { $0.tags = Self.tags(in: text) }
            })
    }

    private static func tags(in text: String) -> [String] {
        text.split { $0 == "," || $0.isNewline }.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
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
        Text(
            "Only you can see the video until it goes public. If the upload finishes after that time, it goes public as soon as it’s up."
        )
        .font(.callout)
        .foregroundStyle(.secondary)
    }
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
