import Foundation

/// The videos in `~/Movies/Nitrate`, each a folder with a `nitrate.json`. Follows what happens in that folder.
@MainActor @Observable
final class Library {
    /// Newest first.
    private(set) var videos: [Video] = []
    /// Folders of videos that cannot be read.
    private(set) var damaged: [URL] = []

    /// Called and waited for before the app deletes a video.
    @ObservationIgnored var leaving: [(UUID) async -> Void] = []
    /// Called when a video is no longer there: deleted, moved out of the folder, or not readable any more.
    @ObservationIgnored var gone: [(UUID) -> Void] = []
    /// Called before the user's contents are read to put an agent's change into them, and before the user goes back to an older
    /// version, so that an open editor writes its last edits. Nothing else may change the contents from then until the version
    /// is taken in.
    @ObservationIgnored var beforeTakingIn: [(UUID) -> Void] = []
    /// Called after another version became the current one.
    @ObservationIgnored var takenIn: [(UUID) -> Void] = []
    /// Called after a video got another owner.
    @ObservationIgnored var moved: [(UUID) -> Void] = []
    /// Called after a video got another thumbnail, or none.
    @ObservationIgnored var gotThumbnail: [(UUID) -> Void] = []
    /// Whether an upload of the video waits or runs. Neither its owner nor its form can be changed then. The line of jobs
    /// answers it.
    @ObservationIgnored var isUploading: (UUID) -> Bool = { _ in false }

    @ObservationIgnored private let root: URL
    @ObservationIgnored private let trash: URL?
    @ObservationIgnored private var watch: FolderWatch?

    enum Problem: LocalizedError, Equatable {
        case noName, noSuchVideo, fixedKindOrShape, uploading
        /// With the reason from `canMove`.
        case cannotMove(String)

        var errorDescription: String? {
            switch self {
            case .noName, .noSuchVideo, .fixedKindOrShape: nil
            case .uploading:
                "Cancel the upload to change these details. You can keep editing the video, but those edits won’t be in this upload."
            case .cannotMove(let reason): reason
            }
        }
    }

    init(places: Places) {
        root = places.videos
        trash = places.trash
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        watch = FolderWatch(root) { [weak self] in self?.read() }
        read()
    }

    func video(_ id: UUID) -> Video? {
        videos.first { $0.id == id }
    }

    /// The folder of the current version.
    func currentFolder(_ id: UUID) -> URL? {
        guard let video = video(id), let current = video.current else { return nil }
        return video.versionFolder(current)
    }

    func create(_ new: NewVideo) throws -> Video {
        let name = new.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw Problem.noName }
        let video = Video(
            name: name, owner: new.owner, kind: new.kind, shape: new.kind?.shape ?? new.shape, request: new.request,
            style: new.style, folder: freeFolder(for: name))
        let disk = FileManager.default
        try disk.createDirectory(at: root, withIntermediateDirectories: true)
        try disk.createDirectory(at: video.folder, withIntermediateDirectories: false)
        do {
            try write(video)
            for entry in ["files", "media", "versions", "work"] {
                try disk.createDirectory(at: video.folder.appending(path: entry), withIntermediateDirectories: false)
            }
        } catch {
            try? disk.removeItem(at: video.folder)
            throw error
        }
        show(videos + [video], damaged: damaged)
        return video
    }

    /// Changes a video and writes it to disk at once. When that fails, everything stays as it was. An empty name is not
    /// taken, and a kind brings its shape. While there is a version the shape is fixed, and the kind changes only together with
    /// the owner, which `move` changes.
    func update(_ id: UUID, _ change: (inout Video) throws -> Void) throws {
        guard let index = videos.firstIndex(where: { $0.id == id }) else { throw Problem.noSuchVideo }
        let old = videos[index]
        var video = old
        try change(&video)
        video.name = video.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if video.name.isEmpty { video.name = old.name }
        if let kind = video.kind { video.shape = kind.shape }
        if old.current != nil, video.shape != old.shape || (video.kind != old.kind && video.owner == old.owner) {
            throw Problem.fixedKindOrShape
        }
        guard video != old else { return }
        try write(video)
        videos[index] = video
        if video.thumbnail != old.thumbnail { gotThumbnail.forEach { $0(id) } }
    }

    /// Changes who a video is for, together with other fields. From "Other" to a channel it gets the kind that fits its shape,
    /// and a Saved one becomes Ready. In "Other" it has no kind and keeps its shape. Playlists that were chosen for another
    /// channel are emptied.
    func move(_ id: UUID, to owner: Owner, also change: (inout Video) throws -> Void = { _ in }) throws {
        guard let old = video(id) else { throw Problem.noSuchVideo }
        let moves = old.owner != owner
        if moves, let reason = canMove(old) { throw Problem.cannotMove(reason) }
        try update(id) {
            if moves {
                $0.owner = owner
                $0.kind = owner == .other ? nil : $0.kind ?? $0.shape.kind
                if owner != .other, $0.status == .saved { $0.status = .ready }
                if let channel = owner.channel, let before = $0.form.playlistsOf, before != channel {
                    $0.form.choose([], of: channel)
                }
            }
            try change(&$0)
        }
        if moves { moved.forEach { $0(id) } }
    }

    /// Why a video has to stay with its owner, or nothing when it can be moved.
    func canMove(_ video: Video) -> String? {
        if video.status == .posted { return "You can’t move a video once it’s been posted." }
        return isUploading(video.id) ? "Cancel the upload before moving this video." : nil
    }

    func delete(_ id: UUID) async throws {
        for leave in leaving { await leave(id) }
        guard let video = video(id) else { return }
        try delete(folder: video.folder)
    }

    /// Deletes a damaged folder, which has no ID.
    func delete(folder: URL) throws {
        try Outside.trash(folder, to: trash)
        read()
    }

    private func write(_ video: Video) throws {
        try JSONFile.write(video, to: video.folder.appending(path: "nitrate.json"))
    }

    private func freeFolder(for name: String) -> URL {
        let name = name.asFileName
        var folder = root.appending(path: name, directoryHint: .isDirectory)
        var number = 2
        while FileManager.default.fileExists(atPath: folder.path) {
            folder = root.appending(path: "\(name) \(number)", directoryHint: .isDirectory)
            number += 1
        }
        return folder
    }

    // MARK: Following the folder

    private func read() {
        var found: [Video] = []
        var broken: [URL] = []
        let disk = FileManager.default
        let entries = (try? disk.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? []
        for entry in entries where (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            let folder = root.appending(path: entry.lastPathComponent, directoryHint: .isDirectory)
            let file = folder.appending(path: "nitrate.json")
            if var video = try? JSONFile.read(Video.self, from: file) {
                video.folder = folder
                found.append(video)
            } else if disk.fileExists(atPath: file.path) || disk.fileExists(atPath: folder.appending(path: "versions").path) {
                broken.append(folder)
            }
        }
        for copies in Dictionary(grouping: found, by: \.id).values where copies.count > 1 {
            let original = original(of: copies)
            for var copy in copies where copy != original {
                found.removeAll { $0 == copy }
                copy.id = UUID()
                if (try? write(copy)) != nil { found.append(copy) } else { broken.append(copy.folder) }
            }
        }
        show(found, damaged: broken)
    }

    /// The one of several folders with the same ID that keeps it: the one created first. Finder gives a copy the date of
    /// the original; then it is the folder that was known already, and at the start the one that was put here first. Dates
    /// less than a second apart count as the same, since not every copy keeps the fractions.
    private func original(of copies: [Video]) -> Video {
        let known = video(copies[0].id)?.folder
        func dates(_ video: Video) -> (created: Date, added: Date) {
            let values = try? video.folder.resourceValues(forKeys: [.creationDateKey, .addedToDirectoryDateKey])
            return (values?.creationDate ?? .distantFuture, values?.addedToDirectoryDate ?? .distantFuture)
        }
        return copies.min { one, other in
            let (first, second) = (dates(one), dates(other))
            if abs(first.created.timeIntervalSince(second.created)) >= 1 { return first.created < second.created }
            if one.folder == known || other.folder == known { return one.folder == known }
            return first.added < second.added
        }!
    }

    private func show(_ found: [Video], damaged broken: [URL]) {
        let found = found.sorted { ($0.created, $0.folder.path) > ($1.created, $1.folder.path) }
        let broken = broken.sorted { $0.path < $1.path }
        let lost = Set(videos.map(\.id)).subtracting(found.map(\.id))
        if found != videos { videos = found }
        if broken != damaged { damaged = broken }
        for id in lost { gone.forEach { $0(id) } }
    }
}
