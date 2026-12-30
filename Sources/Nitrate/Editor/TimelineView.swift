import SwiftUI

/// Everything in a video by its time, in four rows. A click goes to its moment and selects what is there. What is dragged goes
/// to another place, and what is pulled at its edges gets shorter or longer.
struct TimelineView: View {
    private struct Axis {
        /// How many points a second takes.
        let scale: Double
        /// Where 0 is.
        let zero: Double

        func x(_ time: Double) -> Double { zero + time * scale }
    }

    private static let titles = 104.0
    private static let ruler = 22.0
    /// The free space before the start and after the end.
    private static let edge = 10.0
    private static let widestFrame = 12.0

    @Local private var position = ScrollPosition(edge: .leading)
    /// The part of the timeline that is in view.
    @Local private var visible = CGRect.zero
    /// The zoom when a pinch began, where the pointer is in that part, and the moment that is there.
    @Local private var pinched: (zoom: Double, place: Double, time: Double)?
    @Local private var drag: TimelineDrag?
    /// It also becomes false when macOS breaks a drag off.
    @GestureState private var isDragging = false
    /// Whether the pointer is at an edge that can be pulled.
    @Local private var isAtEdge = false
    let editor: Editor
    let session: EditSession
    let preview: Preview
    let tallest: Double

    private var rows: [TimelineRow] { TimelineRow.all(of: preview) }

    /// How many points a second takes.
    private var scale: Double { drag?.scale ?? scale(editor.zoom) }

    private func scale(_ zoom: Double) -> Double {
        max(1, visible.width - 2 * Self.edge) / max(0.001, preview.times.length) * zoom
    }

    var body: some View {
        let rows = rows
        let height = height(of: rows)
        ScrollView(.vertical) {
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(rows) { row in
                        HStack(spacing: 0) {
                            Text(row.title)
                            Spacer(minLength: 0)
                            switch row.kind {
                            case .top: AddMenu(editor: editor)
                            case .captions: AddButton("Add caption") { editor.addCaption() }
                            case .sounds: AddButton("Add sound…") { Task { await editor.addSounds() } }
                            case .scenes: EmptyView()
                            }
                        }
                        .frame(height: row.lineHeight)
                        .frame(height: row.height + row.gap, alignment: .top)
                    }
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.top, Self.ruler)
                .padding(.leading, 16)
                .padding(.trailing, 2)
                .frame(width: Self.titles, alignment: .leading)
                ScrollView(.horizontal) {
                    lines(rows, axis(rows))
                        .frame(
                            width: max(preview.times.length, drag?.length ?? 0) * scale + 2 * Self.edge, height: height,
                            alignment: .topLeading
                        )
                        .contentShape(.rect)
                        .gesture(dragging(rows).exclusively(before: SpatialTapGesture().onEnded { click(at: $0.location, rows) }))
                        .onContinuousHover { hover in
                            if case .active(let point) = hover, let grip = grip(at: point, rows) {
                                isAtEdge = grip.part != .middle
                            } else {
                                isAtEdge = false
                            }
                        }
                        .pointerStyle(isAtEdge ? .columnResize : nil)
                }
                .scrollPosition($position)
                .onScrollGeometryChange(for: CGRect.self, of: \.visibleRect) { visible = $1 }
                .simultaneousGesture(pinch)
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: min(drag?.height ?? height, tallest))
        .onChange(of: Double(preview.contents.fps) * Self.widestFrame / scale(1), initial: true) {
            editor.largestZoom = max(1, $1)
            editor.zoom(to: editor.zoom)
        }
        // Rounded, since after a drag it is the same but for the last digits.
        .onChange(of: (scale * 1000).rounded() / 1000) { keepPlace(from: $0, to: $1) }
        .onChange(of: isDragging) { if !isDragging { endDrag() } }
    }

    private func height(of rows: [TimelineRow]) -> Double {
        Self.ruler + rows.map { $0.height + $0.gap }.reduce(0, +) + 8
    }

    /// While a scene is pulled at its start its end stays in place, so that the edge stays under the mouse.
    private func axis(_ rows: [TimelineRow]) -> Axis {
        guard let drag, drag.part == .start, case .scene = drag.thing.selection,
            let now = rows.flatMap(\.things).first(where: { $0.selection == drag.thing.selection })
        else { return Axis(scale: scale, zero: Self.edge) }
        return Axis(scale: scale, zero: Self.edge + (drag.thing.end - now.end) * scale)
    }

    private func lines(_ rows: [TimelineRow], _ axis: Axis) -> some View {
        ZStack(alignment: .topLeading) {
            Ruler(from: visible.minX, scale: axis.scale, zero: axis.zero, length: preview.times.length, fps: preview.contents.fps)
                .frame(width: visible.width, height: Self.ruler)
                .offset(x: visible.minX)
            VStack(spacing: 0) {
                ForEach(rows) { row in
                    ZStack(alignment: .topLeading) {
                        RoundedRectangle(cornerRadius: 5).fill(.quaternary.opacity(0.4))
                        ForEach(row.things) { thing in
                            let isMoving = drag?.part == .middle && drag?.thing.selection == thing.selection
                            block(thing, row, axis).opacity(isMoving ? 0.35 : 1)
                        }
                        if let drag, let now = row.things.first(where: { $0.selection == drag.thing.selection }) {
                            dragged(drag, now, row, axis)
                        }
                    }
                    .frame(height: row.height)
                    .padding(.bottom, row.gap)
                }
            }
            .padding(.top, Self.ruler)
            if drag == nil { clipButtons(axis).offset(y: Self.ruler + rows[0].height + 1) }
            Moment(preview: preview) { time in
                Playhead()
                    .offset(x: axis.x(time) - Playhead.width / 2)
                    .onChange(of: time) { follow(time) }
            }
        }
    }

    /// The buttons that put an own clip between two scenes, before the first and after the last, as many as there is room for.
    private func clipButtons(_ axis: Axis) -> some View {
        let scenes = preview.times.scenes
        var places: [(index: Int, x: Double)] = []
        for next in 0...scenes.count {
            let before = next > 0 ? scenes[next - 1].end : 0
            let after = next < scenes.count ? scenes[next].start : before
            let x = axis.x(next > 0 ? (before + after) / 2 : after)
            let index = next < scenes.count ? preview.contents.scenes.firstIndex { $0.id == scenes[next].id } : nil
            if x - (places.last?.x ?? -.infinity) >= ClipButton.width {
                places.append((index ?? preview.contents.scenes.count, x))
            }
        }
        return ForEach(places, id: \.index) { place in
            ClipButton { Task { await editor.addSceneClips(at: place.index) } }
                .offset(x: place.x - ClipButton.width / 2)
        }
    }

    /// Only what is in view is drawn, so that a name stays readable while the start of a long thing is not.
    @ViewBuilder
    private func block(_ thing: TimelineRow.Thing, _ row: TimelineRow, _ axis: Axis, floats: Bool = false) -> some View {
        let start = max(axis.x(thing.start), visible.minX - 20)
        let end = min(axis.x(thing.end), visible.maxX + 20)
        if end > start {
            let isSelected = session.selection == thing.selection
            Text(thing.name)
                .font(.caption)
                .lineLimit(1)
                .padding(.horizontal, 6)
                .padding(.leading, max(0, visible.minX - start))
                .opacity(end - start < 44 ? 0 : 1)
                .frame(width: max(3, end - start - 1), height: row.lineHeight, alignment: .leading)
                .background(row.color.opacity(isSelected ? 0.6 : 0.3), in: .rect(cornerRadius: 5))
                .background(.background.opacity(floats ? 1 : 0), in: .rect(cornerRadius: 5))
                .overlay {
                    if isSelected { RoundedRectangle(cornerRadius: 5).strokeBorder(row.color, lineWidth: 2) }
                }
                .clipShape(.rect(cornerRadius: 5))
                .help(thing.name)
                .accessibilityElement()
                .accessibilityLabel(thing.name)
                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
                .accessibilityAction {
                    preview.jump(to: thing.start)
                    session.selection = thing.selection
                }
                .offset(x: start, y: row.top(of: thing.line))
        }
    }

    /// What shows while a thing is dragged: where it will go, or what is cut off at the edge that is pulled.
    @ViewBuilder
    private func dragged(_ drag: TimelineDrag, _ now: TimelineRow.Thing, _ row: TimelineRow, _ axis: Axis) -> some View {
        switch drag.part {
        case .start: cutPart(from: now.start - now.cutStart, to: now.start, line: now.line, row, axis)
        case .end: cutPart(from: now.end, to: now.end + now.cutEnd, line: now.line, row, axis)
        case .middle:
            block(drag.moved, row, axis, floats: true).shadow(radius: 4, y: 2)
            if let place = newPlace(of: drag) {
                Capsule().fill(.primary).frame(width: 3, height: row.height).offset(x: axis.x(place.time) - 2)
            }
        }
    }

    private func cutPart(from start: Double, to end: Double, line: Int, _ row: TimelineRow, _ axis: Axis) -> some View {
        RoundedRectangle(cornerRadius: 5)
            .fill(row.color.opacity(0.12))
            .strokeBorder(row.color.opacity(0.7), style: StrokeStyle(dash: [4, 3]))
            .frame(width: max(0, (end - start) * axis.scale - 1), height: row.lineHeight)
            .offset(x: axis.x(start), y: row.top(of: line))
    }

    private func click(at point: CGPoint, _ rows: [TimelineRow]) {
        preview.jump(to: (point.x - Self.edge) / scale)
        if let hit = hit(at: point, rows) { session.selection = hit.thing?.selection }
    }

    private func hit(at point: CGPoint, _ rows: [TimelineRow]) -> (row: TimelineRow, thing: TimelineRow.Thing?)? {
        let time = (point.x - Self.edge) / scale
        let slack = 3 / scale
        var top = Self.ruler
        for row in rows {
            if point.y >= top, point.y < top + row.height {
                let line = Int((point.y - top) / (row.lineHeight + TimelineRow.lineGap))
                let near = row.things.filter { $0.line == line && time > $0.start - slack && time < $0.end + slack }
                return (row, near.first { time >= $0.start && time < $0.end } ?? near.first)
            }
            top += row.height + row.gap
        }
        return nil
    }

    // MARK: Dragging

    private func dragging(_ rows: [TimelineRow]) -> some Gesture {
        DragGesture(minimumDistance: 3)
            .updating($isDragging) { _, isDragging, _ in isDragging = true }
            .onChanged { mouse in
                if drag == nil { beginDrag(at: mouse.startLocation, rows) }
                guard var drag else { return }
                drag.distance = mouse.translation.width / drag.scale
                self.drag = drag
                pull(drag)
            }
    }

    /// The thing at a point that can be dragged, and which part of it is there.
    private func grip(at point: CGPoint, _ rows: [TimelineRow]) -> (thing: TimelineRow.Thing, part: TimelineDrag.Part)? {
        guard let thing = hit(at: point, rows)?.thing else { return nil }
        let (start, end) = (Self.edge + thing.start * scale, Self.edge + thing.end * scale)
        let reach = min(8, (end - start) / 4)
        return (thing, point.x < start + reach ? .start : point.x > end - reach ? .end : .middle)
    }

    private func beginDrag(at point: CGPoint, _ rows: [TimelineRow]) {
        guard let (thing, part) = grip(at: point, rows) else { return }
        if preview.playing { preview.pause() }
        session.selection = thing.selection
        drag = TimelineDrag(
            thing: thing, part: part, fps: preview.contents.fps, scale: scale, length: preview.times.length,
            height: height(of: rows))
    }

    /// An edge moves at once. What is moved goes to its new place when it is let go.
    private func pull(_ drag: TimelineDrag) {
        let lengths = preview.lengths(for: drag.thing.selection)
        try? session.change(group: "drag") {
            switch (drag.thing.selection, drag.part) {
            case (_, .middle): break
            case (.scene(let id), _): try $0.cutScene(id, start: drag.cuts.start, end: drag.cuts.end)
            case (let part, .start): $0.pull(part, start: drag.start, lengths: lengths)
            case (let part, .end): $0.pull(part, end: drag.end, lengths: lengths)
            }
        }
    }

    private func endDrag() {
        guard let drag else { return }
        // Zoomed in, everything stays where it is, although the video can have another length now.
        let isZoomed = editor.zoom > 1
        withAnimation(isZoomed ? nil : .snappy(duration: 0.25)) {
            if drag.part == .middle {
                if case .scene(let id) = drag.thing.selection {
                    if let place = newPlace(of: drag) { try? session.change { try $0.moveScene(id, to: place.index) } }
                } else if drag.isMoved {
                    session.change { $0.place(drag.thing.selection, at: drag.start) }
                }
            }
            if isZoomed {
                editor.zoom(to: drag.scale / scale(1))
                scroll(to: visible.minX + Self.edge - axis(rows).zero)
            }
            self.drag = nil
        }
        session.endGroup()
    }

    /// Where a scene goes when it is let go now, or nothing when it stays in its place.
    private func newPlace(of drag: TimelineDrag) -> (index: Int, time: Double)? {
        guard case .scene = drag.thing.selection else { return nil }
        let scenes = preview.contents.scenes.map { Selection.scene($0.id) }
        let otherScenes = scenes.filter { $0 != drag.thing.selection }
        let others = rows[0].things.filter { $0.selection != drag.thing.selection }
        let middle = (drag.start + drag.end) / 2
        let next = others.firstIndex { ($0.start + $0.end) / 2 > middle } ?? others.count
        let index = next < others.count ? otherScenes.firstIndex(of: others[next].selection) : otherScenes.count
        guard let index, index != scenes.firstIndex(of: drag.thing.selection) else { return nil }
        let before = next > 0 ? others[next - 1].end : 0
        let after = next < others.count ? others[next].start : before
        return (index, next > 0 ? (before + after) / 2 : after)
    }

    // MARK: Zooming and scrolling

    private var pinch: some Gesture {
        MagnifyGesture()
            .onChanged { pinch in
                let place = pinch.startLocation.x
                let start = pinched ?? (editor.zoom, place, time(at: place, scale))
                pinched = start
                editor.zoom(to: start.zoom * pinch.magnification)
            }
            .onEnded { _ in pinched = nil }
    }

    /// The moment at a place in the part that is in view.
    private func time(at place: Double, _ scale: Double) -> Double {
        (visible.minX + place - Self.edge) / scale
    }

    /// While pinching the moment under the pointer stays where it is, and otherwise the present one.
    private func keepPlace(from old: Double, to new: Double) {
        let present = Self.edge + preview.time * old - visible.minX
        let isInView = (0...visible.width).contains(present)
        let place = pinched?.place ?? (isInView ? present : visible.width / 2)
        let time = pinched?.time ?? time(at: place, old)
        scroll(to: Self.edge + time * new - place)
    }

    /// Goes no further than the timeline.
    private func scroll(to x: Double) {
        position.scrollTo(x: max(0, min(x, preview.times.length * scale + 2 * Self.edge - visible.width)))
    }

    /// Turns the page when the present moment leaves the view.
    private func follow(_ time: Double) {
        guard drag == nil else { return }
        let x = Self.edge + time * scale
        if x < visible.minX || x > visible.maxX { scroll(to: x - Self.edge) }
    }
}

/// A plus beside the title of a row.
private struct AddButton: View {
    let title: String
    let action: () -> Void

    init(_ title: String, action: @escaping () -> Void) {
        (self.title, self.action) = (title, action)
    }

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: "plus").labelStyle(.iconOnly).frame(width: 20, height: 18).contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .help(title)
    }
}

/// The plus beside the title of the things on top, which offers the three kinds of them.
private struct AddMenu: View {
    let editor: Editor

    var body: some View {
        Menu {
            Button("Add clip…") { Task { await editor.addClips() } }
            Button("Add picture…") { Task { await editor.addPictures() } }
            Button("Add text") { editor.addText() }
        } label: {
            Label("On top", systemImage: "plus")
                .labelStyle(.iconOnly)
                .frame(width: 20, height: 18)
                .contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        // As quiet as the other buttons of the rows. A menu takes no colour.
        .opacity(0.55)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("On top")
    }
}

/// A small plus under the place between two scenes.
private struct ClipButton: View {
    static let width = 16.0

    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("Add your own clip as a scene…", systemImage: "plus.circle.fill")
                .labelStyle(.iconOnly)
                .symbolRenderingMode(.hierarchical)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: Self.width, height: 14)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("Add your own clip as a scene…")
    }
}

/// A row with its things. Those that play at the same time stand in lines below each other.
struct TimelineRow: Identifiable {
    struct Thing: Identifiable {
        let selection: Selection
        let name: String
        var start: Double
        var end: Double
        /// How many seconds are cut off at its start and end, and can be pulled out again.
        var cutStart = 0.0
        var cutEnd = 0.0
        var line = 0

        var id: Selection { selection }
    }

    enum Kind {
        case scenes, top, captions, sounds
    }

    /// Between its lines.
    static let lineGap = 2.0

    let kind: Kind
    let title: String
    let color: Color
    let lineHeight: Double
    let things: [Thing]
    private let lines: Int

    var id: Kind { kind }
    var height: Double { top(of: lines) - Self.lineGap }
    /// Between it and the next row. Under the scenes are the buttons for own clips.
    var gap: Double { kind == .scenes ? 16 : 6 }

    func top(of line: Int) -> Double { Double(line) * (lineHeight + Self.lineGap) }

    private init(_ kind: Kind, _ title: String, _ color: Color, lineHeight: Double, _ things: [Thing]) {
        self.kind = kind
        self.title = title
        self.color = color
        self.lineHeight = lineHeight
        var ends: [Double] = []
        self.things = things.sorted { $0.start < $1.start }.map { thing in
            var thing = thing
            thing.line = ends.firstIndex { $0 <= thing.start + Frames.tolerance } ?? ends.count
            if thing.line == ends.count { ends.append(thing.end) } else { ends[thing.line] = thing.end }
            return thing
        }
        lines = max(1, ends.count)
    }

    @MainActor static func all(of preview: Preview) -> [TimelineRow] {
        let (contents, times) = (preview.contents, preview.times)
        func things<Item: Part>(
            _ placed: [Placed], _ items: [Item], _ selection: (String) -> Selection, _ name: (Item) -> String,
            cuts: (Item) -> (start: Double, end: Double) = { _ in (0, 0) }
        ) -> [Thing] {
            placed.compactMap { placed in
                items.first { $0.id == placed.id }.map {
                    Thing(
                        selection: selection(placed.id), name: name($0), start: placed.start, end: placed.end,
                        cutStart: cuts($0).start, cutEnd: cuts($0).end)
                }
            }
        }
        return [
            TimelineRow(
                .scenes, "Scenes", .blue, lineHeight: 26,
                things(times.scenes, contents.scenes, Selection.scene, \.name, cuts: { ($0.cutStart, $0.cutEnd) })),
            TimelineRow(
                .top, "On top", .purple, lineHeight: 18,
                things(times.top, contents.top, Selection.top, \.name) { thing in
                    let length = thing.type == .clip ? thing.file.flatMap { preview.clipLengths[$0] } : nil
                    return (thing.cutStart, max(0, (length ?? 0) - thing.cutStart - (thing.to - thing.from)))
                }),
            TimelineRow(
                .captions, "Captions", .orange, lineHeight: 18,
                things(times.captions, contents.captions, Selection.caption, \.text)),
            TimelineRow(
                .sounds, "Sounds", .green, lineHeight: 18,
                // Where they end is not known before they were opened.
                preview.lengths == nil
                    ? []
                    : things(times.sounds, contents.sounds, Selection.sound, \.name, cuts: { ($0.cutStart, $0.cutEnd) })),
        ]
    }
}

/// The times above the rows, as many as there is room for. It is as wide as the view and draws the part from `from` on.
private struct Ruler: View {
    let from: Double
    let scale: Double
    /// Where 0 is.
    let zero: Double
    let length: Double
    let fps: Int

    /// The seconds between two times.
    private var step: Double {
        let steps = [0.1, 0.2, 0.5, 1, 2, 5, 10, 15, 30, 60, 120, 300, 600]
        return steps.first { $0 * scale >= 64 } ?? 1800
    }

    var body: some View {
        Canvas { context, size in
            let step = step
            let first = max(0, Int((from - zero) / scale / step) - 1)
            let last = min(Int(length / step), Int((from - zero + size.width) / scale / step) + 1)
            guard first <= last else { return }
            for index in first...last {
                for part in 0..<5 {
                    let time = (Double(index) + Double(part) / 5) * step
                    if time > length { break }
                    let x = zero + time * scale - from
                    let tick = CGRect(x: x, y: size.height - (part == 0 ? 10 : 7), width: 1, height: part == 0 ? 7 : 4)
                    context.fill(Path(tick), with: .style(.tertiary))
                }
                let text = Text(label(Double(index) * step)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                context.draw(text, at: CGPoint(x: zero + Double(index) * step * scale - from + 7, y: 7), anchor: .leading)
            }
        }
        .accessibilityHidden(true)
    }

    private func label(_ time: Double) -> String {
        let tenths = Int((time * 10).rounded())
        let clock = "\(tenths / 600):" + String(format: "%02d", tenths / 10 % 60)
        return step < 1 ? "\(clock).\(tenths % 10)" : clock
    }
}

/// The line at the present moment.
private struct Playhead: View {
    static let width = 9.0

    var body: some View {
        ZStack(alignment: .top) {
            Rectangle().frame(width: 1.5)
            UnevenRoundedRectangle(cornerRadii: .init(topLeading: 2, bottomLeading: 4.5, bottomTrailing: 4.5, topTrailing: 2))
                .frame(height: 11)
        }
        .frame(width: Self.width)
        .foregroundStyle(.red)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
