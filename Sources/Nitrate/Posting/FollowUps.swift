import Foundation

/// Something to do at YouTube that does not stand in the line of jobs.
enum FollowUp: Codable, Equatable, Sendable {
    /// Has YouTube forget an upload, or deletes the video there when it has arrived.
    case endUpload(address: URL, size: Int64)
    /// Sends the picture at this full path. For a Short that waits until YouTube has finished processing the video.
    case thumbnail(path: String)
    /// Adds the video to a playlist.
    case playlist(Playlist)

    /// The part of a post it brings to YouTube.
    var part: Undone.Part? {
        switch self {
        case .endUpload: nil
        case .thumbnail: .thumbnail
        case .playlist(let playlist): .playlist(playlist)
        }
    }
}

/// Does what is left to do at YouTube, each step on its own. The steps are in `follow-ups.json` in the app's data until
/// YouTube has done them, and wait there for the internet and the sign-in. The pictures they send are in `follow-ups/` next
/// to it.
@MainActor @Observable
final class FollowUps {
    private struct Entry: Codable {
        var id = UUID()
        var step: FollowUp
        /// YouTube's ID of the post it is for.
        let post: String?
        let video: UUID
        let channel: String
    }

    private struct Stored: Codable {
        var steps: [Entry]
    }

    /// How long it waits before it asks again whether YouTube has finished processing a video. After 20 times it is ten times
    /// as long.
    @ObservationIgnored var processingPause = Duration.seconds(30)

    private var entries: [Entry]
    @ObservationIgnored private var running: [UUID: Task<Void, Never>] = [:]
    /// How often in a row YouTube had trouble with a step.
    @ObservationIgnored private var troubles: [UUID: Int] = [:]
    @ObservationIgnored private let youtube: YouTube
    @ObservationIgnored private let library: Library
    @ObservationIgnored private let channels: Channels
    @ObservationIgnored private let online: Online
    @ObservationIgnored private let file: URL
    @ObservationIgnored private let pictures: URL

    init(places: Places, youtube: YouTube, library: Library, channels: Channels, online: Online) {
        self.youtube = youtube
        self.library = library
        self.channels = channels
        self.online = online
        file = places.support.appending(path: "follow-ups.json")
        pictures = places.support.appending(path: "follow-ups", directoryHint: .isDirectory)
        entries = (try? JSONFile.read(Stored.self, from: file))?.steps ?? []
        online.tryAgain.append { [weak self] in self?.resume() }
        channels.statusChanged.append { [weak self] in self?.resume() }
        library.gone.append { [weak self] id in self?.drop { $0.video == id } }
    }

    /// The picture of a thumbnail is copied, so that it can go away afterwards.
    func add(_ steps: [FollowUp], for post: String?, of video: UUID, channel: String) {
        for step in steps {
            var entry = Entry(step: step, post: post, video: video, channel: channel)
            if case .thumbnail(let path) = step {
                do {
                    let copy = pictures.appending(path: entry.id.uuidString)
                    try FileManager.default.createDirectory(at: pictures, withIntermediateDirectories: true)
                    try FileManager.default.copyItem(at: URL(filePath: path), to: copy)
                    entry.step = .thumbnail(path: copy.path)
                } catch {
                    finish(entry, undone: error.localizedDescription)
                    continue
                }
            }
            entries.append(entry)
        }
        write()
        resume()
    }

    /// The parts of a post that are still on their way to YouTube.
    func waiting(for post: String) -> [Undone.Part] {
        entries.filter { $0.post == post }.compactMap(\.step.part)
    }

    /// Starts every step that does not run and whose channel is signed in to. Those of a video that went away while the app was
    /// closed are dropped.
    func resume() {
        drop { library.video($0.video) == nil }
        for entry in entries where running[entry.id] == nil && isConnected(entry.channel) {
            running[entry.id] = Task {
                await run(entry)
                running[entry.id] = nil
            }
        }
    }

    // MARK: Parts of a post

    /// Tries a part again that did not get through, and waits until YouTube has answered. The thumbnail is the one the video was
    /// posted with.
    func retry(_ part: Undone.Part, of post: String) async {
        guard let video = library.videos.first(where: { $0.posts.contains { $0.id == post } }),
            let sent = video.posts.first(where: { $0.id == post })
        else { return }
        if !waiting(for: post).contains(where: { $0.isSame(as: part) }) {
            let step: FollowUp? =
                switch part {
                case .thumbnail: sent.values.thumbnail.map { .thumbnail(path: video.folder.appending(path: $0).path) }
                case .playlist(let playlist): .playlist(playlist)
                }
            guard let step else { return }
            add([step], for: post, of: video.id, channel: sent.channel)
        }
        let entry = entries.first { $0.post == post && $0.step.part?.isSame(as: part) == true }
        if let entry { await running[entry.id]?.value }
    }

    /// Takes off a part that is still on its way, so that it cannot undo a later change. Gives whether there was one.
    @discardableResult
    func drop(_ part: Undone.Part, of post: String) -> Bool {
        let waits = waiting(for: post).contains { $0.isSame(as: part) }
        drop { $0.post == post && $0.step.part?.isSame(as: part) == true }
        return waits
    }

    /// Takes off the thumbnails and playlists for a channel.
    func dropParts(for channel: String) {
        drop { $0.channel == channel }
    }

    /// What ends an upload stays.
    private func drop(where isDropped: (Entry) -> Bool) {
        let dropped = entries.filter { $0.step.part != nil && isDropped($0) }
        guard !dropped.isEmpty else { return }
        for entry in dropped { running[entry.id]?.cancel() }
        remove(dropped)
    }

    // MARK: Running

    /// Waits for the running steps of a channel, and stops them when that takes too long. They stay for the next time.
    func finish(of channel: String, within limit: Duration) async {
        let tasks = entries.filter { $0.channel == channel }.compactMap { running[$0.id] }
        let end = Task {
            try await Task.sleep(for: limit)
            tasks.forEach { $0.cancel() }
        }
        for task in tasks { await task.value }
        end.cancel()
    }

    private func run(_ entry: Entry) async {
        do {
            switch entry.step {
            case .endUpload(let address, let size):
                try await youtube.endUpload(at: address, size: size, for: entry.channel)
            case .thumbnail(let path):
                guard let post = entry.post else { break }
                if library.video(entry.video)?.kind == .short { try await waitForProcessing(of: post, entry) }
                let (data, type) = try await Thumbnail.load(URL(filePath: path))
                try await youtube.setThumbnail(data, type: type, video: post, channel: entry.channel)
            case .playlist(let playlist):
                guard let post = entry.post else { break }
                _ = try await youtube.addToPlaylist(playlist.id, video: post, channel: entry.channel)
            }
            if !Task.isCancelled { finish(entry) }
        } catch _ where Task.isCancelled {
        } catch YouTubeProblem.offline {
            online.tryLater()
        } catch YouTubeProblem.signInLost {
            // It goes on by itself after the next sign-in, unless that has been already.
            if isConnected(entry.channel) { online.tryLater() }
        } catch let problem as YouTubeProblem where problem.isGooglesFault {
            let count = troubles[entry.id, default: 0] + 1
            troubles[entry.id] = count
            if entry.step.part == nil || count < 5 { return online.tryLater() }
            // A part of a post is given up after the fifth in a row.
            finish(entry, undone: problem.localizedDescription)
        } catch {
            if entry.step.part != nil { finish(entry, undone: error.localizedDescription) }
        }
    }

    private func waitForProcessing(of post: String, _ entry: Entry) async throws {
        var asked = 0
        while try await !youtube.processed(post, channel: entry.channel) {
            troubles[entry.id] = nil
            asked += 1
            try await Task.sleep(for: asked < 20 ? processingPause : processingPause * 10)
        }
    }

    /// Takes off a step that is over, and writes on the post whether its part got through.
    private func finish(_ entry: Entry, undone reason: String? = nil) {
        if let part = entry.step.part {
            // When the disk is full the step is tried again at the next start.
            try? library.update(entry.video) { video in
                guard let index = video.posts.firstIndex(where: { $0.id == entry.post }) else { return }
                let place = video.posts[index].undone.firstIndex { $0.part.isSame(as: part) }
                switch (place, reason) {
                case (let place?, let reason?): video.posts[index].undone[place].reason = reason
                case (nil, let reason?): video.posts[index].undone.append(Undone(part: part, reason: reason))
                case (let place?, nil): video.posts[index].undone.remove(at: place)
                case (nil, nil): break
                }
            }
        }
        remove([entry])
    }

    private func remove(_ gone: [Entry]) {
        entries.removeAll { entry in gone.contains { $0.id == entry.id } }
        write()
        for entry in gone {
            troubles[entry.id] = nil
            if case .thumbnail = entry.step {
                try? FileManager.default.removeItem(at: pictures.appending(path: entry.id.uuidString))
            }
        }
    }

    private func isConnected(_ channel: String) -> Bool {
        channels.channel(channel)?.status == .connected
    }

    /// When the disk is full the steps are done all the same.
    private func write() {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONFile.write(Stored(steps: entries), to: file)
    }
}
