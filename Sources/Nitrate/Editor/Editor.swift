import Foundation

/// The video that is open in the editor.
@MainActor @Observable
final class Editor {
    private static let resolutionKey = "previewResolution"

    let video: UUID
    /// Nothing when the video could not be opened.
    private(set) var session: EditSession?
    private(set) var preview: Preview?
    /// That of the version before, which shows until the new one has drawn its first picture.
    private(set) var leaving: Preview?
    /// Whether the first version has drawn its first picture.
    private(set) var isReady = false
    /// Why the video could not be opened.
    private(set) var problem: String?
    /// The one last used, also for the next video.
    var resolution: Resolution {
        didSet {
            preview?.resolution = resolution
            model?.places.preferences.set(resolution.rawValue, forKey: Self.resolutionKey)
        }
    }
    /// How many times longer than its place the timeline is.
    private(set) var zoom = 1.0
    /// The timeline sets it, since it depends on its width.
    var largestZoom = 1.0
    /// The files that could not be added, with the reasons.
    var notAdded: [(file: String, reason: String)] = []

    @ObservationIgnored private weak var model: AppModel?

    init(video: UUID, model: AppModel) {
        self.video = video
        self.model = model
        resolution = model.places.preferences.string(forKey: Self.resolutionKey).flatMap(Resolution.init) ?? .full
        takeVersion()
    }

    /// Takes the contents of the current version, at first and whenever it is another one.
    func takeVersion() {
        guard let model else { return }
        do {
            if let session {
                try session.startAnew()
            } else {
                let new = try EditSession(video: video, library: model.library)
                new.changed = { [weak self] in self?.preview?.show($0) }
                new.written = { [weak model, video] in model?.pictures.edited(video) }
                new.notWritten = { [weak model] in model?.notSaved = $0 }
                session = new
            }
            problem = nil
        } catch {
            session = nil
            problem = error.localizedDescription
        }
    }

    /// Shows the version, whose folder is given. When there was one before, the new one shows at the same time.
    func open(_ folder: URL) async {
        guard let session else { return closePreviews() }
        let new = Preview(folder: folder, contents: session.contents)
        new.resolution = resolution
        if let old = preview {
            old.pause()
            new.jump(to: old.time)
            leaving?.close()
            leaving = old
        }
        preview = new
        await new.ready()
        guard preview === new else { return }
        isReady = true
        leaving?.close()
        leaving = nil
    }

    /// Selects what is at a point of the picture, in pixels of the video from its upper left corner, and opens its control.
    func click(at point: CGPoint) async {
        guard let session, let preview else { return }
        session.control = nil
        guard let (thing, control) = await preview.hit(at: point) else { return }
        session.selection = await isVideoWide(control, in: thing, of: preview) ? nil : thing
        session.control = control
    }

    /// Something in a page can also belong to a control of the whole video.
    private func isVideoWide(_ control: String?, in thing: Selection, of preview: Preview) async -> Bool {
        guard preview.contents.controls.contains(where: { $0.name == control }) else { return false }
        let scene: String? = if case .scene(let id) = thing { id } else { nil }
        let own = (try? await preview.controls(of: scene)) ?? []
        return !own.contains { $0.name == control }
    }

    func zoom(to new: Double) {
        zoom = min(max(1, new), largestZoom)
    }

    func zoomIn() { zoom(to: zoom * 1.5) }
    func zoomOut() { zoom(to: zoom / 1.5) }

    // MARK: Adding

    /// Adds a caption at the present moment.
    func addCaption() {
        preview?.pause()
        guard let session, let preview else { return }
        session.add { $0.addCaption("Your caption", at: preview.time) }
    }

    /// Adds a text on top at the present moment.
    func addText() {
        preview?.pause()
        guard let session, let preview else { return }
        session.add { $0.addTop($0.newText("Your text", at: preview.time)) }
    }

    /// Asks for sound files and adds each at the present moment.
    func addSounds() async {
        await add(.sound) { $0.addSound($1.path, name: $1.name, length: $1.length, at: $2) }
    }

    /// Asks for clips and puts each on top at the present moment.
    func addClips() async {
        await add(.clip) { $0.addTop($0.newClip($1.path, length: $1.length, at: $2)) }
    }

    /// Asks for pictures and puts each on top at the present moment.
    func addPictures() async {
        await add(.picture) { $0.addTop($0.newPicture($1.path, at: $2)) }
    }

    /// Asks for clips and puts them one after the other between the scenes, the first at the index. Shows where the last one
    /// starts.
    func addSceneClips(at index: Int) async {
        var next = index
        await add(.clip) { contents, file, _ in
            defer { next += 1 }
            return contents.addClip(file.path, name: file.name, length: file.length, at: min(next, contents.scenes.count))
        }
        guard next > index, let preview, case .scene(let id) = session?.selection else { return }
        if let clip = preview.times.scenes.first(where: { $0.id == id }) { preview.jump(to: clip.start) }
    }

    /// A file of the user that is in the video's files now.
    private struct Added {
        let path: String
        let name: String
        /// 0 for a picture.
        let length: Double
    }

    /// The edit gets the present moment too.
    private func add(_ kind: OwnFile.Kind, _ edit: (inout Contents, Added, Double) -> Selection) async {
        preview?.pause()
        for file in await Outside.chooseFiles() {
            do {
                guard let copy = try await model?.library.add(file, as: kind, to: video) else { return }
                let length = kind == .picture ? 0 : try await OwnFile.length(copy)
                guard let session, let preview else { return }
                let added = Added(
                    path: "/files/\(copy.lastPathComponent)", name: file.deletingPathExtension().lastPathComponent,
                    length: length)
                if kind != .picture { preview.know(length, of: added.path) }
                session.add { edit(&$0, added, preview.time) }
            } catch {
                notAdded.append((file.lastPathComponent, error.localizedDescription))
            }
        }
    }

    /// Writes the last edits as well.
    func close() {
        session?.endWords()
        session?.save()
        if session?.isEdited == true { model?.pictures.refresh(video) }
        closePreviews()
    }

    private func closePreviews() {
        preview?.close()
        leaving?.close()
        (preview, leaving) = (nil, nil)
    }
}
