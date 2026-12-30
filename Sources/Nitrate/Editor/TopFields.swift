import SwiftUI

/// What can be changed about a clip, a picture or a text on top.
struct TopFields: View {
    let session: EditSession
    let thing: Top
    let preview: Preview

    var body: some View {
        let part = Selection.top(thing.id)
        let span = session.contents.span(of: part, preview.times)
        let lengths = preview.lengths(for: part)
        Section {
            if thing.type == .text {
                WordsField(session: session, part: part)
                FontPicker(session: session, id: thing.id, font: thing.font ?? Fonts.system)
                pixels("Size", \.measure)
                HStack {
                    Text("Color")
                    Spacer()
                    ColorField(title: "Color", color: thing.color ?? "", session: session) { contents, color in
                        contents.changeTop(thing.id) { $0.color = color }
                    }
                }
            }
            if thing.type == .clip {
                VolumeField(volume: thing.volume, session: session) { $0.setVolume($1, of: part) }
            }
        } header: {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout).foregroundStyle(.secondary)
                if thing.type != .text { Text(thing.name).font(.headline).lineLimit(2).help(thing.name) }
            }
        }
        Section {
            pixels("Center from left", \.x)
            pixels("Center from top", \.y)
            if thing.type != .text { pixels("Width", \.measure) }
        }
        Section {
            // The start of a clip can be pulled only as far as it has been cut, so this one moves it.
            SecondsField("From", span.start, in: session) {
                if thing.type == .clip { $0.place(part, at: $1) } else { $0.pull(part, start: $1, lengths: lengths) }
            }
            SecondsField("To", span.end, in: session) { $0.pull(part, end: $1, lengths: lengths) }
            if thing.type == .clip {
                SecondsField("Trim from start", thing.cutStart, in: session) {
                    $0.cutStart(of: part, $1, lengths: lengths)
                }
            }
            BelongsPicker(session: session, part: part, scene: thing.scene)
        }
        Section { RemovalButton(removal, of: part, in: session) }
    }

    private var least: CGSize { preview.drawn[thing.id]?.least ?? .zero }

    private var title: String {
        switch thing.type {
        case .clip: "Clip"
        case .picture: "Picture"
        case .text: "Text"
        }
    }

    private var removal: String {
        switch thing.type {
        case .clip: "Remove clip"
        case .picture: "Remove picture"
        case .text: "Remove text"
        }
    }

    /// In pixels of the video.
    private func pixels(_ title: String, _ value: WritableKeyPath<Top, Double>) -> some View {
        LabeledContent(title) {
            NumberField(title, thing[keyPath: value], format: .number.precision(.fractionLength(0)), in: session) {
                contents, new in contents.changeTop(thing.id, least: least) { $0[keyPath: value] = new }
            }
            .frame(width: 56)
        }
    }
}

/// The font families on this Mac. The file of the one that is picked is copied into the video.
private struct FontPicker: View {
    private static let families = NSFontManager.shared.availableFontFamilies

    @Environment(AppModel.self) private var model
    /// Why the font could not be copied.
    @Local private var problem: String?
    let session: EditSession
    let id: String
    let font: String

    var body: some View {
        Picker("Font", selection: Binding { font } set: { new in Task { await pick(new) } }) {
            Text("System font").tag(Fonts.system)
            Divider()
            // One of another Mac.
            if font != Fonts.system, !Self.families.contains(font) { Text(font).tag(font) }
            ForEach(Self.families, id: \.self) { Text($0).tag($0) }
        }
        .alert("Couldn’t copy the font into the video", because: $problem)
    }

    private func pick(_ family: String) async {
        do {
            try await model.library.addFont(family, to: session.video)
            session.change { $0.changeTop(id) { $0.font = family } }
        } catch {
            problem = error.localizedDescription
        }
    }
}
