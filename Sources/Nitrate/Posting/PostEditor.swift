import Foundation

/// What YouTube has of a post.
struct Remote {
    /// What YouTube does not tell is as it was last sent. Playlists the video is still on its way to are among them.
    var values: FormValues
    /// Everything YouTube gave, by its parts.
    var parts: [String: Any]
    /// The ID of the video's entry in each playlist, by the playlist's ID.
    var entries: [String: String]
}

/// Something that was changed did not get through to YouTube.
struct NotSent: LocalizedError {
    /// Whether the rest did.
    let partly: Bool
    let reason: String

    var errorDescription: String? { reason }
}

/// Reads what YouTube has of a post, and changes it there. What it learns is written on the post.
@MainActor
struct PostEditor {
    enum Problem: LocalizedError {
        case subscribersFixed, dateFixed

        var errorDescription: String? {
            switch self {
            case .subscribersFixed: "You can only choose whether to notify subscribers when you upload the video."
            case .dateFixed: "You can’t schedule a video that’s already been public."
            }
        }
    }

    let youtube: YouTube
    let library: Library
    let channels: Channels
    let followUps: FollowUps

    /// Nothing when YouTube no longer has the video.
    func read(_ post: Post, of video: UUID) async throws -> Remote? {
        guard let parts = try await youtube.video(post.id, channel: post.channel) else {
            change(post, of: video) { $0.deleted = true }
            return nil
        }
        let playlists = try await channels.readPlaylists(of: post.channel)
        let entries = try await youtube.entries(of: post.id, in: playlists.map(\.id), channel: post.channel)
        let waiting = followUps.waiting(for: post.id)
        var values = YouTubeVideo.values(in: parts, known: now(post, of: video).values)
        values.playlists = playlists.filter { playlist in
            entries[playlist.id] != nil || waiting.contains { $0.isSame(as: .playlist(playlist)) }
        }
        change(post, of: video) {
            $0.deleted = false
            $0.take(values)
        }
        return Remote(values: values, parts: parts, entries: entries)
    }

    /// Sends the fields that are set, on top of what YouTube has at that moment, and gives what it has then. When a part does
    /// not get through the others are sent all the same, and `NotSent` is thrown at the end.
    func send(_ changes: Form, to post: Post, of video: UUID) async throws -> Remote {
        if changes.tellSubscribers != nil { throw Problem.subscribersFixed }
        guard var remote = try await read(post, of: video) else { throw YouTubeProblem.videoGone }
        if changes.when?.date != nil, now(post, of: video).everPublic { throw Problem.dateFixed }
        let problems = changes.problems(over: remote.values)
        guard problems.isEmpty else { throw NotPostable(problems: problems) }
        var wanted = changes.values(over: remote.values)
        if wanted.category == .leftToYouTube { wanted.category = YouTubeVideo.usualCategory }

        var reasons: [String] = []
        var partly = false
        var isOffline = false
        func attempt(_ part: Undone.Part? = nil, _ failed: String = "", _ step: () async throws -> Void) async throws {
            if isOffline { return }
            do {
                try await step()
                partly = true
                change(post, of: video) {
                    $0.take(remote.values)
                    if let part { $0.undone.removeAll { $0.part.isSame(as: part) } }
                }
            } catch {
                try Task.checkCancellation()
                if case YouTubeProblem.signInLost = error { throw error }
                if case YouTubeProblem.offline = error { isOffline = true }
                reasons.append(failed + error.localizedDescription)
            }
        }

        var before = remote.values
        // YouTube does not tell this one, so it is sent whenever it is set.
        if let altered = changes.altered { before.altered = !altered }
        let parts = YouTubeVideo.changed(remote.parts, from: before, to: wanted)
        if !parts.isEmpty {
            try await attempt {
                let body = try JSONSerialization.data(withJSONObject: parts.merging(["id": post.id]) { $1 })
                let now = try await youtube.update(body, parts: parts.keys.sorted(), channel: post.channel)
                remote.parts.merge(now) { $1 }
                var known = remote.values
                known.altered = wanted.altered
                remote.values = YouTubeVideo.values(in: remote.parts, known: known)
            }
        }
        for playlist in remote.values.playlists where !wanted.playlists.contains(where: { $0.id == playlist.id }) {
            try await attempt {
                followUps.drop(.playlist(playlist), of: post.id)
                if let entry = remote.entries[playlist.id] {
                    try await youtube.removeFromPlaylist(entry, channel: post.channel)
                }
                remote.entries[playlist.id] = nil
                remote.values.playlists.removeAll { $0.id == playlist.id }
            }
        }
        for playlist in wanted.playlists where !remote.values.playlists.contains(where: { $0.id == playlist.id }) {
            try await attempt(.playlist(playlist), "Couldn’t add the video to “\(playlist.title)”. ") {
                remote.entries[playlist.id] = try await youtube.addToPlaylist(
                    playlist.id, video: post.id, channel: post.channel)
                remote.values.playlists.append(playlist)
            }
        }
        if let path = changes.thumbnail {
            try await attempt(.thumbnail, "Couldn’t set the thumbnail. ") {
                try await send(thumbnail: path, to: post, of: video)
                remote.values.thumbnail = path
            }
        }
        if !reasons.isEmpty { throw NotSent(partly: partly, reason: reasons.joined(separator: "\n")) }
        return remote
    }

    /// That of a Short that YouTube has not finished processing is left to the follow-ups.
    private func send(thumbnail path: String, to post: Post, of id: UUID) async throws {
        guard let video = library.video(id) else { throw Library.Problem.noSuchVideo }
        let file = video.folder.appending(path: path)
        let (data, type) = try await Thumbnail.load(file)
        let waits = video.kind == .short ? try await !youtube.processed(post.id, channel: post.channel) : false
        // The one before would take the place of this one later.
        let dropped = followUps.drop(.thumbnail, of: post.id)
        if waits {
            return followUps.add([.thumbnail(path: file.path)], for: post.id, of: id, channel: post.channel)
        }
        do {
            try await youtube.setThumbnail(data, type: type, video: post.id, channel: post.channel)
        } catch {
            if dropped, let old = now(post, of: id).values.thumbnail {
                let step = FollowUp.thumbnail(path: video.folder.appending(path: old).path)
                followUps.add([step], for: post.id, of: id, channel: post.channel)
            }
            throw error
        }
    }

    /// A video whose folder was copied in Finder has the same posts as its copy, so the ID of a post alone is not enough.
    private func now(_ post: Post, of video: UUID) -> Post {
        library.video(video)?.posts.first { $0.id == post.id } ?? post
    }

    /// When the disk is full YouTube has it all the same.
    private func change(_ post: Post, of video: UUID, _ change: (inout Post) -> Void) {
        try? library.update(video) { video in
            video.posts.firstIndex { $0.id == post.id }.map { change(&video.posts[$0]) }
        }
    }
}
