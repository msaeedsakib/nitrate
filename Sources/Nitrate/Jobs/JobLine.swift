import Foundation

/// The jobs in the order they are done, one at a time. They are in `jobs.json` in the app's data, and each has a clone of its
/// video in `jobs/<job>/` next to it.
@MainActor @Observable
final class JobLine {
    private static let folderKey = "savedFolder"

    private(set) var jobs: [Job] = []

    /// Called before a video is cloned, so that an open editor writes its last edits.
    @ObservationIgnored var beforeCloning: (UUID) throws -> Void = { _ in }

    @ObservationIgnored private var current: (id: UUID, task: Task<Void, Never>)?
    /// Keeps the Mac from going to sleep by itself.
    @ObservationIgnored private var activity: (any NSObjectProtocol)?
    @ObservationIgnored private let places: Places
    @ObservationIgnored private let library: Library
    @ObservationIgnored private let steps: [JobType: any JobStep]
    @ObservationIgnored private let file: URL
    @ObservationIgnored private let clones: URL

    private struct Stored: Codable {
        var jobs: [Job]
    }

    init(places: Places, library: Library, steps: [JobType: any JobStep] = [.save: SaveStep()]) {
        self.places = places
        self.library = library
        self.steps = steps
        file = places.support.appending(path: "jobs.json")
        clones = places.support.appending(path: "jobs", directoryHint: .isDirectory)
        jobs = (try? JSONFile.read(Stored.self, from: file))?.jobs ?? []
    }

    // MARK: What is in the line

    /// The jobs of a video that wait or run.
    func running(for video: UUID) -> [Job] {
        jobs.filter { $0.video == video && $0.isUnfinished }
    }

    func failed(_ type: JobType, for video: UUID) -> Job? {
        jobs.last { $0.video == video && $0.type == type && $0.state == .failed }
    }

    /// The folder a job's clone is in, laid out like that of a video.
    func folder(of job: Job) -> URL {
        clones.appending(path: job.id.uuidString, directoryHint: .isDirectory)
    }

    /// The folder of the version in the clone.
    func version(of job: Job) -> URL {
        folder(of: job).appending(path: "versions/\(job.version)", directoryHint: .isDirectory)
    }

    /// The folder a file was last saved to.
    var lastFolder: URL {
        places.preferences.string(forKey: Self.folderKey).map { URL(filePath: $0, directoryHint: .isDirectory) }
            ?? places.downloads
    }

    // MARK: Changing the line

    /// Saves the video as it is now. A failed save of the same video is taken off.
    @discardableResult
    func save(_ video: UUID, to place: URL, keepsExisting: Bool = false) throws -> Job {
        let failed = jobs.filter { $0.video == video && $0.type == .save && $0.state == .failed }
        let job = try add(
            Job(type: .save, video: video, place: place, keepsExisting: keepsExisting), replacing: failed)
        places.preferences.set(place.deletingLastPathComponent().path, forKey: Self.folderKey)
        return job
    }

    /// Puts a failed job at the end of the line, with the video as it is now.
    func retry(_ id: UUID) throws {
        guard let job = jobs.first(where: { $0.id == id && $0.state == .failed }) else { return }
        var again = job
        (again.state, again.progress, again.reason, again.added) = (.waiting, 0, nil, .now)
        try add(again, replacing: [job])
    }

    /// Takes a job off, a failed one too. One that runs is stopped first, which this waits for.
    func cancel(_ id: UUID) async {
        guard let current, current.id == id else { return remove(id) }
        current.task.cancel()
        await current.task.value
    }

    /// Goes on with the jobs that were not finished when the app ended. One that was being made starts anew.
    func resume() {
        for job in jobs where job.state == .making && job.id != current?.id {
            if let place = job.place { VideoFile.removeTemporary(job.id, beside: place) }
            change(job.id) { ($0.state, $0.progress) = (.waiting, 0) }
        }
        runNext()
    }

    /// Changes a job and writes it down.
    func change(_ id: UUID, _ change: (inout Job) -> Void) {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        change(&jobs[index])
        // When the disk is full the line goes on all the same.
        try? write()
    }

    /// Shows a progress in whole percents. It is not written down, since the step starts anew after the app ended.
    func show(_ progress: Double, of id: UUID) {
        let progress = (progress * 100).rounded(.down) / 100
        guard let index = jobs.firstIndex(where: { $0.id == id }), jobs[index].progress != progress else { return }
        jobs[index].progress = progress
    }

    /// Puts a job with a clone of its video at the end of the line, in place of others. When that fails they stay.
    @discardableResult
    private func add(_ job: Job, replacing old: [Job]) throws -> Job {
        try beforeCloning(job.video)
        guard let video = library.video(job.video), let version = video.current else { throw Library.Problem.noSuchVideo }
        var job = job
        (job.name, job.version) = (video.name, version)
        let before = jobs
        do {
            try clone(video, for: job)
            jobs.removeAll { old.contains($0) }
            jobs.append(job)
            try write()
        } catch {
            jobs = before
            removeFolder(of: job)
            throw error
        }
        for old in old where old.id != job.id { removeFolder(of: old) }
        runNext()
        return job
    }

    private func clone(_ video: Video, for job: Job) throws {
        removeFolder(of: job)
        let folder = folder(of: job)
        let version = version(of: job)
        try FileManager.default.createDirectory(at: version.deletingLastPathComponent(), withIntermediateDirectories: true)
        try VersionFolder.copy(video.versionFolder(job.version), to: version)
        for (name, _) in VersionFolder.links {
            try VersionFolder.copy(video.folder.appending(path: name), to: folder.appending(path: name))
        }
    }

    private func remove(_ id: UUID) {
        guard let job = jobs.first(where: { $0.id == id }) else { return }
        jobs.removeAll { $0.id == id }
        try? write()
        removeFolder(of: job)
    }

    private func removeFolder(of job: Job) {
        try? FileManager.default.removeItem(at: folder(of: job))
    }

    private func write() throws {
        try FileManager.default.createDirectory(at: places.support, withIntermediateDirectories: true)
        try JSONFile.write(Stored(jobs: jobs), to: file)
    }

    // MARK: Running

    private func runNext() {
        guard current == nil else { return }
        guard let job = jobs.first(where: { $0.state == .waiting }), let step = steps[job.type] else {
            if let activity { ProcessInfo.processInfo.endActivity(activity) }
            return activity = nil
        }
        if activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Making a video file")
        }
        change(job.id) { $0.state = .making }
        current = (job.id, Task {
            do {
                try await step.run(job, line: self)
                remove(job.id)
            } catch {
                if Task.isCancelled {
                    remove(job.id)
                } else {
                    change(job.id) { ($0.state, $0.reason) = (.failed, Self.reason(error)) }
                }
            }
            current = nil
            runNext()
        })
    }

    private static func reason(_ error: any Error) -> String {
        guard let failure = error as? SceneFailure else { return error.localizedDescription }
        return switch failure.scene {
        case Stage.captionsPage: "Couldn’t show the captions. \(failure.message)"
        case Stage.ownPage: "Couldn’t show the clips, pictures and text on top. \(failure.message)"
        default: "The scene “\(failure.scene)” stopped working. \(failure.message)"
        }
    }
}
