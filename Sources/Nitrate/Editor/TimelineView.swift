import SwiftUI

/// Everything in a video by its time, in four rows. A click goes to its moment and selects what is there.
struct TimelineView: View {
    private static let titles = 84.0
    private static let ruler = 22.0
    private static let gap = 6.0
    /// The free space before the start and after the end.
    private static let edge = 10.0
    private static let widestFrame = 12.0

    @Local private var position = ScrollPosition(edge: .leading)
    /// The part of the timeline that is in view.
    @Local private var visible = CGRect.zero
    /// The zoom when a pinch began, where the pointer is in that part, and the moment that is there.
    @Local private var pinched: (zoom: Double, place: Double, time: Double)?
    let editor: Editor
    let session: EditSession
    let preview: Preview
    let tallest: Double

    private var rows: [TimelineRow] { TimelineRow.all(of: preview) }

    /// How many points a second takes.
    private var scale: Double { scale(editor.zoom) }

    private func scale(_ zoom: Double) -> Double {
        max(1, visible.width - 2 * Self.edge) / max(0.001, preview.times.length) * zoom
    }

    var body: some View {
        let rows = rows
        let height = Self.ruler + rows.map { $0.height + Self.gap }.reduce(0, +) + 8
        ScrollView(.vertical) {
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: Self.gap) {
                    ForEach(rows) { row in
                        Text(row.title).frame(height: row.lineHeight).frame(height: row.height, alignment: .top)
                    }
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.top, Self.ruler)
                .padding(.leading, 16)
                .frame(width: Self.titles, alignment: .leading)
                ScrollView(.horizontal) {
                    lines(rows)
                        .frame(width: preview.times.length * scale + 2 * Self.edge, height: height, alignment: .topLeading)
                        .contentShape(.rect)
                        .gesture(SpatialTapGesture().onEnded { click(at: $0.location, rows) })
                }
                .scrollPosition($position)
                .onScrollGeometryChange(for: CGRect.self, of: \.visibleRect) { visible = $1 }
                .simultaneousGesture(pinch)
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: min(height, tallest))
        .onChange(of: Double(preview.contents.fps) * Self.widestFrame / scale(1), initial: true) {
            editor.largestZoom = max(1, $1)
            editor.zoom(to: editor.zoom)
        }
        .onChange(of: editor.zoom) { keepPlace(from: $0, to: $1) }
    }

    private func lines(_ rows: [TimelineRow]) -> some View {
        ZStack(alignment: .topLeading) {
            Ruler(from: visible.minX, scale: scale, edge: Self.edge, length: preview.times.length, fps: preview.contents.fps)
                .frame(width: visible.width, height: Self.ruler)
                .offset(x: visible.minX)
            VStack(spacing: Self.gap) {
                ForEach(rows) { row in
                    ZStack(alignment: .topLeading) {
                        RoundedRectangle(cornerRadius: 5).fill(.quaternary.opacity(0.4))
                        ForEach(row.things) { thing in block(thing, row) }
                    }
                    .frame(height: row.height)
                }
            }
            .padding(.top, Self.ruler)
            Moment(preview: preview) { time in
                Playhead()
                    .offset(x: Self.edge + time * scale - Playhead.width / 2)
                    .onChange(of: time) { follow(time) }
            }
        }
    }

    /// Only what is in view is drawn, so that a name stays readable while the start of a long thing is not.
    @ViewBuilder
    private func block(_ thing: TimelineRow.Thing, _ row: TimelineRow) -> some View {
        let start = max(Self.edge + thing.start * scale, visible.minX - 20)
        let end = min(Self.edge + thing.end * scale, visible.maxX + 20)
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

    private func click(at point: CGPoint, _ rows: [TimelineRow]) {
        let time = (point.x - Self.edge) / scale
        preview.jump(to: time)
        var top = Self.ruler
        for row in rows {
            let line = Int((point.y - top) / (row.lineHeight + TimelineRow.gap))
            if point.y >= top, point.y < top + row.height {
                let slack = 3 / scale
                let near = row.things.filter { $0.line == line && time > $0.start - slack && time < $0.end + slack }
                session.selection = (near.first { time >= $0.start && time < $0.end } ?? near.first)?.selection
                return
            }
            top += row.height + Self.gap
        }
    }

    // MARK: Zooming and scrolling

    private var pinch: some Gesture {
        MagnifyGesture()
            .onChanged { pinch in
                let place = pinch.startLocation.x
                let start = pinched ?? (editor.zoom, place, time(at: place, editor.zoom))
                pinched = start
                editor.zoom(to: start.zoom * pinch.magnification)
            }
            .onEnded { _ in pinched = nil }
    }

    /// The moment at a place in the part that is in view.
    private func time(at place: Double, _ zoom: Double) -> Double {
        (visible.minX + place - Self.edge) / scale(zoom)
    }

    /// While pinching the moment under the pointer stays where it is, and otherwise the present one.
    private func keepPlace(from old: Double, to new: Double) {
        let present = Self.edge + preview.time * scale(old) - visible.minX
        let isInView = (0...visible.width).contains(present)
        let place = pinched?.place ?? (isInView ? present : visible.width / 2)
        let time = pinched?.time ?? time(at: place, old)
        position.scrollTo(x: max(0, Self.edge + time * scale(new) - place))
    }

    /// Turns the page when the present moment leaves the view.
    private func follow(_ time: Double) {
        let x = Self.edge + time * scale
        if x < visible.minX || x > visible.maxX { position.scrollTo(x: max(0, x - Self.edge)) }
    }
}

/// A row with its things. Those that play at the same time stand in lines below each other.
struct TimelineRow: Identifiable {
    struct Thing: Identifiable {
        let selection: Selection
        let name: String
        let start: Double
        let end: Double
        var line = 0

        var id: Selection { selection }
    }

    static let gap = 2.0

    let title: String
    let color: Color
    let lineHeight: Double
    let things: [Thing]
    private let lines: Int

    var id: String { title }
    var height: Double { top(of: lines) - Self.gap }

    func top(of line: Int) -> Double { Double(line) * (lineHeight + Self.gap) }

    private init(_ title: String, _ color: Color, lineHeight: Double, _ things: [Thing]) {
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
            _ placed: [Placed], _ items: [Item], _ selection: (String) -> Selection, _ name: (Item) -> String
        ) -> [Thing] {
            placed.compactMap { placed in
                items.first { $0.id == placed.id }.map {
                    Thing(selection: selection(placed.id), name: name($0), start: placed.start, end: placed.end)
                }
            }
        }
        return [
            TimelineRow("Scenes", .blue, lineHeight: 26, things(times.scenes, contents.scenes, Selection.scene, \.name)),
            TimelineRow("On top", .purple, lineHeight: 18, things(times.top, contents.top, Selection.top, \.name)),
            TimelineRow("Captions", .orange, lineHeight: 18, things(times.captions, contents.captions, Selection.caption, \.text)),
            TimelineRow(
                "Sounds", .green, lineHeight: 18,
                // Where they end is not known before they were opened.
                preview.lengths == nil ? [] : things(times.sounds, contents.sounds, Selection.sound, \.name)),
        ]
    }
}

extension Top {
    fileprivate var name: String {
        text ?? file.map { URL(filePath: $0).deletingPathExtension().lastPathComponent } ?? ""
    }
}

/// The times above the rows, as many as there is room for. It is as wide as the view and draws the part from `from` on.
private struct Ruler: View {
    let from: Double
    let scale: Double
    let edge: Double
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
            let first = max(0, Int((from - edge) / scale / step) - 1)
            let last = min(Int(length / step), Int((from + size.width) / scale / step) + 1)
            guard first <= last else { return }
            for index in first...last {
                for part in 0..<5 {
                    let time = (Double(index) + Double(part) / 5) * step
                    if time > length { break }
                    let x = edge + time * scale - from
                    let tick = CGRect(x: x, y: size.height - (part == 0 ? 10 : 7), width: 1, height: part == 0 ? 7 : 4)
                    context.fill(Path(tick), with: .style(.tertiary))
                }
                let text = Text(label(Double(index) * step)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                context.draw(text, at: CGPoint(x: edge + Double(index) * step * scale - from + 7, y: 7), anchor: .leading)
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
