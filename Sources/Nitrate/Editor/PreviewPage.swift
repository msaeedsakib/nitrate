import Foundation

/// A page of the preview. It is told what to show and gets there by itself, and leaves out what was overtaken meanwhile.
@MainActor
final class PreviewPage {
    struct Content: Hashable {
        /// The path of the page.
        let page: String
        let span: Span
        /// The controls of the whole video.
        var controls: [Control] = []
        var values: [String: ControlValue] = [:]
        var things: [ShownThing]?
        var captions: [ShownCaption]?
    }

    struct Moment: Hashable {
        let time: Double
        /// When the video was at `time`, while it plays.
        let since: Date?
    }

    private struct State {
        let content: Content
        let quality: Double
        let moment: Moment
    }

    let page: ScenePage
    var path: String { wanted.content.page }
    private(set) var isOpen = false
    /// Whether it does not show yet what it was told.
    var isBusy: Bool { work != nil }

    private var wanted: State
    private var shown: State?
    private var work: Task<Void, Never>?
    private var watch: Task<Void, Never>?
    private let drawn: (([DrawnThing]) -> Void)?
    private let failed: (String) -> Void

    /// The view has to be in a window. `drawn` gets where the things on top are, each time they were drawn anew. `failed` gets
    /// the page's words when it stopped working, and nothing comes after it.
    init(
        _ page: ScenePage, _ content: Content, quality: Double, at moment: Moment, drawn: (([DrawnThing]) -> Void)?,
        failed: @escaping (String) -> Void
    ) {
        self.page = page
        self.drawn = drawn
        self.failed = failed
        wanted = State(content: content, quality: quality, moment: moment)
        work = Task { await catchUp() }
    }

    func show(_ content: Content, quality: Double, at moment: Moment) {
        wanted = State(content: content, quality: quality, moment: moment)
        if work == nil, !isUpToDate { work = Task { await catchUp() } }
    }

    func close() {
        work?.cancel()
        watch?.cancel()
        page.close()
    }

    private var isUpToDate: Bool {
        guard let shown else { return false }
        return shown.moment == wanted.moment && shown.quality == wanted.quality && shown.content == wanted.content
    }

    private func catchUp() async {
        do {
            if !isOpen {
                try await page.open()
                isOpen = true
            }
            while !isUpToDate {
                let next = wanted
                watch?.cancel()
                try await fill(next)
                try await page.place(next.moment.time, in: next.content.span, since: next.moment.since)
                if let drawn { drawn(try await page.drawnThings()) }
                shown = next
                if next.moment.since != nil { watch = Task { await follow() } }
            }
            work = nil
        } catch {
            work = nil
            if !Task.isCancelled { failed(error.localizedDescription) }
        }
    }

    /// A page that plays draws by itself, so somebody has to ask whether it still does.
    private func follow() async {
        do {
            while true {
                try await Task.sleep(for: .milliseconds(500))
                try await page.follow()
            }
        } catch {
            if !Task.isCancelled { failed(error.localizedDescription) }
        }
    }

    private func fill(_ next: State) async throws {
        let (new, old) = (next.content, shown?.content)
        if next.quality != shown?.quality ?? 1 { try await page.quality(next.quality) }
        if let old {
            let before = values(in: old)
            for (name, value) in values(in: new) where before[name] != value { try await page.set(name, value) }
        } else {
            try await page.set(new.controls, new.values)
        }
        if let things = new.things, things != old?.things { try await page.setThings(things) }
        if let captions = new.captions, captions != old?.captions { try await page.setCaptions(captions) }
    }

    /// What every control stands at, also those that were not changed.
    private func values(in content: Content) -> [String: ControlValue] {
        var values: [String: ControlValue] = [:]
        for control in page.controls { values[control.name] = control.value }
        for control in content.controls { values[control.name] = control.value }
        for control in page.controls {
            if let value = content.values[control.name], control.takes(value) { values[control.name] = value }
        }
        return values
    }
}
