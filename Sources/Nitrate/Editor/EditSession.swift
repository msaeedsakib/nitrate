import Foundation

/// The contents of a video that is open in the editor. Every edit shows at once, can be undone, and is written by itself.
@MainActor @Observable
final class EditSession {
    private(set) var contents: Contents {
        didSet {
            if let selection, !contents.has(selection) { self.selection = nil }
        }
    }
    var selection: Selection? {
        didSet {
            control = nil
            isJustAdded = false
            if selection != oldValue {
                endWords()
                endGroup()
            }
        }
    }
    /// The name of the control that was clicked in the picture.
    var control: String?
    /// Whether the user has just added what is selected, and types its words next.
    private(set) var isJustAdded = false
    /// What the user types the words of.
    @ObservationIgnored private var typed: Selection?

    /// Called with what the preview has to show after an edit.
    @ObservationIgnored var changed: (Contents) -> Void = { _ in }
    /// Called after edits were written.
    @ObservationIgnored var written: () -> Void = {}
    /// Called with the reason when edits could not be written. They are kept and written with the next ones.
    @ObservationIgnored var notWritten: (String) -> Void = { _ in }

    private var undoable: [Contents] = []
    private var redoable: [Contents] = []
    @ObservationIgnored private var group: String?
    /// The contents as they were taken from the disk, and as they are there now.
    @ObservationIgnored private var taken: Contents
    @ObservationIgnored private var stored: Contents
    @ObservationIgnored private var writing: Task<Void, Never>?
    let video: UUID
    @ObservationIgnored private let library: Library

    init(video: UUID, library: Library) throws {
        self.video = video
        self.library = library
        let contents = try Self.read(video, library)
        self.contents = contents
        (taken, stored) = (contents, contents)
    }

    /// Takes the contents of another version, which became the current one. There is nothing to undo then.
    func startAnew() throws {
        writing?.cancel()
        writing = nil
        contents = try Self.read(video, library)
        (taken, stored) = (contents, contents)
        (undoable, redoable, group) = ([], [], nil)
    }

    private static func read(_ video: UUID, _ library: Library) throws -> Contents {
        guard let folder = library.currentFolder(video) else { throw Library.Problem.noSuchVideo }
        var contents = try Contents.read(folder)
        contents.giveIDs()
        return contents
    }

    // MARK: Editing

    var canUndo: Bool { !undoable.isEmpty }
    var canRedo: Bool { !redoable.isEmpty }
    /// Whether the contents are others than those that were taken.
    var isEdited: Bool { contents != taken }

    /// Makes an edit. Edits with the same `group` that follow each other are one step to undo, until `endGroup`. Each of them
    /// replaces the one before, so that nothing is left of a number that was typed only half.
    func change(group: String? = nil, _ edit: (inout Contents) throws -> Void) rethrows {
        let isNext = group != nil && group == self.group
        var new = isNext ? undoable.last ?? contents : contents
        try edit(&new)
        guard new != contents else { return }
        if !isNext {
            endGroup()
            undoable.append(contents)
            self.group = group
        }
        redoable = []
        show(new)
    }

    /// Makes an edit that adds something, and selects it.
    func add(_ edit: (inout Contents) -> Selection) {
        endWords()
        var added: Selection?
        change { added = edit(&$0) }
        selection = added
        isJustAdded = true
    }

    /// Changes the words of a caption or an own text while the user types them, until `endWords`.
    func type(_ words: String, into part: Selection) {
        typed = part
        change(group: "words") { $0.setWords(words, of: part) }
    }

    /// Has to be called when the user has typed the words. What has none any more is removed, in the same step to undo.
    func endWords() {
        guard let part = typed else { return }
        typed = nil
        if contents.words(of: part)?.contains(where: { !$0.isWhitespace }) == false {
            try? change(group: group) { try $0.remove(part) }
        }
        endGroup()
    }

    /// Has to be called at the end of a drag, so that the next one is a step of its own.
    func endGroup() {
        // What was dragged can be back where it was.
        if group != nil, undoable.last == contents { undoable.removeLast() }
        group = nil
    }

    func undo() {
        endGroup()
        guard let before = undoable.popLast() else { return }
        redoable.append(contents)
        show(before)
    }

    func redo() {
        endGroup()
        guard let after = redoable.popLast() else { return }
        undoable.append(contents)
        show(after)
    }

    private func show(_ new: Contents) {
        contents = new
        changed(new)
        writeSoon()
    }

    // MARK: Writing

    /// Writes the edits that are not on the disk yet.
    func write() throws {
        writing?.cancel()
        writing = nil
        guard contents != stored, let folder = library.currentFolder(video) else { return }
        try contents.write(to: folder)
        stored = contents
        written()
    }

    /// The same where nobody waits for it.
    func save() {
        do { try write() } catch { notWritten(error.localizedDescription) }
    }

    /// Edits that follow do not put it off.
    private func writeSoon() {
        guard writing == nil else { return }
        writing = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { self?.save() }
        }
    }
}

extension Contents {
    fileprivate func has(_ thing: Selection) -> Bool {
        switch thing {
        case .scene(let id): scenes.contains { $0.id == id }
        case .sound(let id): sounds.contains { $0.id == id }
        case .caption(let id): captions.contains { $0.id == id }
        case .top(let id): top.contains { $0.id == id }
        }
    }
}
