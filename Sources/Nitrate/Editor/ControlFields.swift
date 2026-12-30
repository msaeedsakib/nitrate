import SwiftUI

/// The fields of controls, one row each, with what they stand at.
struct ControlFields: View {
    let controls: [Control]
    let place: ControlPlace
    let session: EditSession
    /// The name of the control the user is typing in.
    let typing: FocusState<String?>.Binding

    var body: some View {
        ForEach(controls, id: \.name) { control in
            ControlField(control: control, place: place, session: session, typing: typing)
                .background { if session.control == control.name { IntoView() } }
        }
    }
}

/// Scrolls to where it is as soon as it appears. A `ScrollViewReader` does nothing in a form.
private struct IntoView: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        // It has no size before the next turn.
        Task { view.scrollToVisible(view.bounds.insetBy(dx: 0, dy: -16)) }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}
}

private struct ControlField: View {
    let control: Control
    let place: ControlPlace
    let session: EditSession
    let typing: FocusState<String?>.Binding

    private var value: ControlValue { session.contents.value(of: control, in: place) }
    private var text: String { if case .text(let text) = value { text } else { "" } }
    private var number: Double { if case .number(let number) = value { number } else { 0 } }

    var body: some View {
        switch control.type {
        case .text:
            VStack(spacing: 6) {
                label
                TextField(control.label, text: Binding { text } set: { change(.text($0)) }, axis: .vertical)
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...5)
                    .focused(typing, equals: control.name)
                    .onSubmit { session.endGroup() }
                    .onChange(of: typing.wrappedValue) { session.endGroup() }
            }
        case .number:
            VStack(spacing: 6) {
                HStack(spacing: 4) {
                    label
                    NumberField(control.label, number, format: .number.precision(.fractionLength(0...4)), in: session) {
                        $0.set(control, to: .number($1), in: place)
                    }
                    .focused(typing, equals: control.name)
                    .frame(width: 56)
                }
                if let min = control.min, let max = control.max {
                    Slider(value: Binding { number } set: { change(.number(control.step(to: $0))) }, in: min...max) {
                        Text(control.label)
                    } onEditingChanged: { isDragged in
                        if !isDragged { session.endGroup() }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                }
            }
        case .color:
            HStack(spacing: 4) {
                label
                ColorField(title: control.label, color: text, session: session) {
                    $0.set(control, to: .text($1), in: place)
                }
            }
        case .choice:
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) {
                    label
                    options
                }
                VStack(alignment: .trailing, spacing: 6) {
                    label
                    options
                }
            }
        case .file:
            VStack(spacing: 6) {
                label
                PictureField(path: text, session: session) { choose(.text($0)) }
            }
        }
    }

    private var label: some View {
        HStack(spacing: 4) {
            Text(control.label)
                .foregroundStyle(session.control == control.name ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                .lineLimit(2)
                .help(control.label)
            Spacer(minLength: 0)
            // Of a video-wide control only the present value is kept.
            if place != .video {
                let isChanged = value != control.value
                // It keeps its place, so that nothing moves while a value is changed.
                Button("Reset to your agent’s value", systemImage: "arrow.uturn.backward") { choose(control.value) }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Reset to your agent’s value")
                    .opacity(isChanged ? 1 : 0)
                    .disabled(!isChanged)
                    .accessibilityHidden(!isChanged)
            }
        }
    }

    private var options: some View {
        Picker(control.label, selection: Binding { text } set: { choose(.text($0)) }) {
            ForEach(control.options ?? [], id: \.self) { Text($0) }
        }
        .labelsHidden()
        .fixedSize()
    }

    private func change(_ value: ControlValue) {
        session.change(group: "\(place) \(control.name)") { $0.set(control, to: value, in: place) }
    }

    private func choose(_ value: ControlValue) {
        session.change { $0.set(control, to: value, in: place) }
    }
}

extension Control {
    /// The slider goes in steps of at most a hundredth of its way, and in whole ones when the agent used only those.
    fileprivate func step(to number: Double) -> Double {
        guard let min, let max, case .number(let own) = value else { return number }
        let isWhole = max - min >= 5 && [min, max, own].allSatisfy { $0 == $0.rounded() }
        let scale = pow(10, isWhole ? 0 : Swift.max(0, 2 - log10(max - min).rounded(.down)))
        return (number * scale).rounded() / scale
    }
}

/// A colour written as `#rrggbb`. What is picked without a longer pause is one step to undo.
struct ColorField: View {
    /// As it was picked, since the colour window would lose the hue of a black or grey written as `#rrggbb`.
    @Local private var picked: Color?
    let title: String
    let color: String
    let session: EditSession
    let edit: (inout Contents, String) -> Void

    private var shown: Binding<Color> {
        Binding {
            if let picked, picked.hex == color.lowercased() { picked } else { Color(hex: color) }
        } set: { new in
            picked = new
            session.change(group: title) { edit(&$0, new.hex) }
        }
    }

    var body: some View {
        ColorPicker(title, selection: shown, supportsOpacity: false)
            .labelsHidden()
            .task(id: picked) {
                guard picked != nil, (try? await Task.sleep(for: .milliseconds(700))) != nil else { return }
                session.endGroup()
            }
    }
}

extension Color {
    fileprivate init(hex: String) {
        let number = Int(hex.dropFirst(), radix: 16) ?? 0
        func share(_ shift: Int) -> Double { Double(number >> shift & 255) / 255 }
        self.init(red: share(16), green: share(8), blue: share(0))
    }

    fileprivate var hex: String {
        let color = resolve(in: EnvironmentValues())
        return "#" + [color.red, color.green, color.blue].map {
            String(format: "%02x", Int((min(max(0, $0), 1) * 255).rounded()))
        }.joined()
    }
}

/// A picture in the video's folder, and the button that chooses another.
private struct PictureField: View {
    @Environment(AppModel.self) private var model
    /// Why the file that was chosen last was not taken.
    @Local private var problem: String?
    let path: String
    let session: EditSession
    let take: (String) -> Void

    private var file: URL? {
        model.library.currentFolder(session.video).flatMap { VersionFolder.file(path, in: $0) }
    }

    var body: some View {
        HStack {
            SmallPicture(file: file, symbol: "photo", width: 64)
            Spacer(minLength: 0)
            Button("Choose picture…") { Task { await choose() } }
        }
        .alert(problem ?? "", isPresented: Binding { problem != nil } set: { if !$0 { problem = nil } }) {}
    }

    private func choose() async {
        guard let picture = await Outside.choosePicture() else { return }
        do {
            try await OwnFile.check(picture, as: .picture)
        } catch {
            problem = "Nitrate can’t read this file as a picture. Choose another file."
            return
        }
        do {
            let copy = try await model.library.add(picture, as: .picture, to: session.video)
            take("/files/\(copy.lastPathComponent)")
        } catch {
            problem = "Couldn’t copy “\(picture.lastPathComponent)”. \(error.localizedDescription)"
        }
    }
}
