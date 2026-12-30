import Foundation

/// Something to do at YouTube that does not stand in the line of jobs.
enum FollowUp: Codable, Equatable, Sendable {
    /// Has YouTube forget an upload, or deletes the video there when it has arrived.
    case endUpload(address: URL, size: Int64)
}

/// Does what is left to do at YouTube, each step on its own. The steps are in `follow-ups.json` in the app's data until
/// YouTube has done them, and wait there for the internet and the sign-in.
@MainActor
final class FollowUps {
    private struct Entry: Codable {
        var id = UUID()
        let step: FollowUp
        /// YouTube's ID of the post it is for.
        let post: String?
        let video: UUID
        let channel: String
    }

    private struct Stored: Codable {
        var steps: [Entry]
    }

    private var entries: [Entry]
    private var running: [UUID: Task<Void, Never>] = [:]
    private let youtube: YouTube
    private let channels: Channels
    private let online: Online
    private let file: URL

    init(places: Places, youtube: YouTube, channels: Channels, online: Online) {
        self.youtube = youtube
        self.channels = channels
        self.online = online
        file = places.support.appending(path: "follow-ups.json")
        entries = (try? JSONFile.read(Stored.self, from: file))?.steps ?? []
        online.tryAgain.append { [weak self] in self?.resume() }
        channels.statusChanged.append { [weak self] in self?.resume() }
    }

    func add(_ steps: [FollowUp], for post: String?, of video: UUID, channel: String) {
        entries += steps.map { Entry(step: $0, post: post, video: video, channel: channel) }
        write()
        resume()
    }

    /// Starts every step that does not run and whose channel is signed in to.
    func resume() {
        for entry in entries where running[entry.id] == nil && channels.channel(entry.channel)?.status == .connected {
            running[entry.id] = Task {
                await run(entry)
                running[entry.id] = nil
            }
        }
    }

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
            }
            entries.removeAll { $0.id == entry.id }
            write()
        } catch YouTubeProblem.offline {
            online.tryLater()
        } catch let problem as YouTubeProblem where problem.isGooglesFault {
            online.tryLater()
        } catch {}
    }

    /// When the disk is full the steps are done all the same.
    private func write() {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONFile.write(Stored(steps: entries), to: file)
    }
}
