import AVFoundation

/// The jobs in the order they are done, one at a time. They are in `jobs.json` in the app's data, and each has a clone of its
/// video in `jobs/<job>/` next to it.
@MainActor @Observable
final class JobLine {
    private static let folderKey = "savedFolder"

    private(set) var jobs: [Job] = []

    /// Called before a video is cloned, so that an open editor writes its last edits.
    @ObservationIgnored var beforeCloning: (UUID) throws -> Void = { _ in }
    @ObservationIgnored var added: () -> Void = {}
    /// Called when a job is done, has failed or is taken off.
    @ObservationIgnored var ended: (Job, JobOutcome) -> Void = { _, _ in }
    /// Called with an upload and YouTube's ID of its video, while the clone is still there.
    @ObservationIgnored var posted: (Job, String) -> Void = { _, _ in }
    /// Called with an upload that ends without a post, when YouTube has something of it.
    @ObservationIgnored var abandoned: (Job) -> Void = { _ in }

    @ObservationIgnored private var waiting: [UUID: [CheckedContinuation<JobOutcome, Never>]] = [:]
    @ObservationIgnored private var current: (id: UUID, task: Task<Void, Never>)?
    /// Whether an upload found no internet since the uploads were last tried.
    @ObservationIgnored private var noInternet = false
    /// Keeps the Mac from going to sleep by itself.
    @ObservationIgnored private var activity: (any NSObjectProtocol)?
    @ObservationIgnored private let places: Places
    @ObservationIgnored let library: Library
    @ObservationIgnored let channels: Channels
    @ObservationIgnored private let online: Online
    @ObservationIgnored private let steps: [JobType: any JobStep]
    @ObservationIgnored private let file: URL
    @ObservationIgnored private let clones: URL

    private struct Stored: Codable {
        var jobs: [Job]
    }

    init(
        places: Places, library: Library, channels: Channels, online: Online = Online(),
        steps: [JobType: any JobStep] = [.save: SaveStep()]
    ) {
        self.places = places
        self.library = library
        self.channels = channels
        self.online = online
        self.steps = steps
        file = places.support.appending(path: "jobs.json")
        clones = places.support.appending(path: "jobs", directoryHint: .isDirectory)
        jobs = (try? JSONFile.read(Stored.self, from: file))?.jobs ?? []
        library.isUploading = { [weak self] id in self?.running(for: id).contains { $0.type == .upload } ?? false }
        online.tryAgain.append { [weak self] in
            self?.noInternet = false
            self?.runNext()
        }
        channels.statusChanged.append { [weak self] in self?.runNext() }
    }

    // MARK: What is in the line

    /// The jobs of a video that wait or run.
    func running(for video: UUID) -> [Job] {
        jobs.filter { $0.video == video && $0.isUnfinished }
    }

    func failed(_ type: JobType, for video: UUID) -> Job? {
        jobs.last { $0.video == video && $0.type == type && $0.state == .failed }
    }

    /// Everything that keeps a video from being posted with these values. A channel that needs sign-in does not, since the
    /// upload waits for it.
    func problems(of video: Video, with form: FormValues, now: Date = .now) -> [FormProblem] {
        var problems: [FormProblem] = []
        if video.current == nil { problems.append(.notMade) }
        if let id = video.owner.channel {
            if channels.channel(id).map({ $0.status == .removed }) ?? true { problems.append(.channelRemoved) }
        } else {
            problems.append(.noChannel)
        }
        if library.isUploading(video.id) { problems.append(.queued) }
        return problems + form.problems(now: now)
    }

    /// The folder a job's clone is in, laid out like that of a video.
    func folder(of job: Job) -> URL {
        clones.appending(path: job.id.uuidString, directoryHint: .isDirectory)
    }

    /// The folder of the version in the clone.
    func version(of job: Job) -> URL {
        folder(of: job).appending(path: "versions/\(job.version)", directoryHint: .isDirectory)
    }

    /// Waits for the end of a job. One that is no longer in the line counts as cancelled.
    func outcome(of id: UUID) async -> JobOutcome {
        guard let job = jobs.first(where: { $0.id == id }) else { return .cancelled }
        if job.state == .failed { return .failed(job.reason ?? "") }
        return await withCheckedContinuation { waiting[id, default: []].append($0) }
    }

    /// The folder a file was last saved to.
    var lastFolder: URL {
        places.preferences.string(forKey: Self.folderKey).map { URL(filePath: $0, directoryHint: .isDirectory) }
            ?? places.downloads
    }

    // MARK: Changing the line

    /// Saves the video as it is now. A failed save of the same video is taken off. Only a file that is there already is
    /// replaced, not one that comes there while the save waits, since the user was not asked about that one.
    @discardableResult
    func save(_ video: UUID, to place: URL, keepsExisting: Bool = false) throws -> Job {
        let keepsExisting = keepsExisting || !FileManager.default.fileExists(atPath: place.path)
        let failed = jobs.filter { $0.video == video && $0.type == .save && $0.state == .failed }
        let job = try add(
            Job(type: .save, video: video, place: place, keepsExisting: keepsExisting), replacing: failed)
        places.preferences.set(place.deletingLastPathComponent().path, forKey: Self.folderKey)
        return job
    }

    /// Posts the video as it is now to its channel. A failed upload of the same video is taken off.
    @discardableResult
    func upload(_ id: UUID, form: FormValues) throws -> Job {
        guard let video = library.video(id) else { throw Library.Problem.noSuchVideo }
        let problems = problems(of: video, with: form)
        guard problems.isEmpty else { throw NotPostable(problems: problems) }
        let upload = Job(
            type: .upload, video: id, form: form, channel: video.owner.channel,
            language: channels.identity(of: video.owner)?.language)
        return try add(upload, replacing: [failed(.upload, for: id)].compactMap(\.self))
    }

    /// Takes off the failed upload of a video. The form stays.
    func dropFailedUpload(of video: UUID) {
        if let job = failed(.upload, for: video) { end(job.id, .cancelled) }
    }

    /// Puts a failed job at the end of the line, with the video and its form as they are now.
    func retry(_ id: UUID) throws {
        guard let job = jobs.first(where: { $0.id == id && $0.state == .failed }) else { return }
        if job.type == .upload {
            guard let video = library.video(job.video) else { throw Library.Problem.noSuchVideo }
            try upload(video.id, form: video.formValues(on: video.owner.channel.flatMap(channels.channel)))
            return
        }
        var again = job
        (again.state, again.progress, again.reason, again.added) = (.waiting, 0, nil, .now)
        try add(again, replacing: [job])
    }

    /// Takes a job off, a failed one too. One that runs is stopped first, which this waits for.
    func cancel(_ id: UUID) async {
        guard let current, current.id == id else { return end(id, .cancelled) }
        current.task.cancel()
        await current.task.value
    }

    /// Takes off all jobs of a video, the last one first, so that none of them starts when the one before it is stopped.
    func cancelAll(of video: UUID) async {
        for job in jobs.reversed() where job.video == video { await cancel(job.id) }
    }

    /// Takes off all uploads to a channel, the failed ones too.
    func cancelUploads(to channel: String) async {
        for job in jobs.reversed() where job.channel == channel { await cancel(job.id) }
    }

    /// Goes on with the jobs that were not finished when the app ended. A file that was being made is made anew, and an upload
    /// goes on where it was. Those of a video that went away meanwhile are taken off.
    func resume() {
        for job in jobs where [.making, .uploading].contains(job.state) && job.id != current?.id {
            if let place = job.place { VideoFile.removeTemporary(job.id, beside: place) }
            change(job.id) { ($0.state, $0.progress) = (.waiting, 0) }
        }
        for job in jobs where job.id != current?.id && library.video(job.video) == nil { end(job.id, .cancelled) }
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
        added()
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

    /// A job that failed stays in the line with its reason, any other is taken off.
    private func end(_ id: UUID, _ outcome: JobOutcome) {
        guard let job = jobs.first(where: { $0.id == id }) else { return }
        if job.address != nil {
            switch outcome {
            case .done: break
            case .failed, .cancelled: abandoned(job)
            }
        }
        if case .failed(let reason) = outcome {
            change(id) { ($0.state, $0.reason, $0.address) = (.failed, reason, nil) }
        } else {
            jobs.removeAll { $0.id == id }
            try? write()
            removeFolder(of: job)
        }
        waiting.removeValue(forKey: id)?.forEach { $0.resume(returning: outcome) }
        ended(job, outcome)
    }

    private func removeFolder(of job: Job) {
        try? FileManager.default.removeItem(at: folder(of: job))
    }

    private func write() throws {
        try FileManager.default.createDirectory(at: places.support, withIntermediateDirectories: true)
        try JSONFile.write(Stored(jobs: jobs), to: file)
    }

    // MARK: Running

    /// Starts the first job in the line that waits for nothing but its turn.
    private func runNext() {
        let freed = jobs.filter { $0.state == .waiting && $0.waitsFor != nil && hindrance(of: $0) == nil }.map(\.id)
        for job in jobs where job.state == .waiting && job.waitsFor != hindrance(of: job) {
            change(job.id) { $0.waitsFor = hindrance(of: job) }
        }
        if !freed.isEmpty {
            // An upload that can go on goes before the others in the line.
            let first = jobs.filter { freed.contains($0.id) }
            jobs.removeAll { freed.contains($0.id) }
            jobs.insert(contentsOf: first, at: jobs.firstIndex { $0.state == .waiting } ?? jobs.endIndex)
            try? write()
        }
        guard current == nil else { return }
        guard let job = jobs.first(where: { $0.state == .waiting && $0.waitsFor == nil }), let step = steps[job.type] else {
            if let activity { ProcessInfo.processInfo.endActivity(activity) }
            return activity = nil
        }
        if activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Saving or uploading a video")
        }
        change(job.id) { $0.state = .making }
        current = (job.id, Task {
            do {
                try await step.run(job, line: self)
                end(job.id, .done(jobs.first { $0.id == job.id } ?? job))
            } catch {
                switch error {
                case _ where Task.isCancelled: end(job.id, .cancelled)
                case YouTubeProblem.signInLost: putBack(job.id)
                case YouTubeProblem.offline:
                    noInternet = true
                    online.tryLater()
                    putBack(job.id)
                default: end(job.id, .failed(Self.reason(error)))
                }
            }
            current = nil
            runNext()
        })
    }

    /// Lets the other jobs go first until an upload can go on. It keeps its file and what YouTube has of it.
    private func putBack(_ id: UUID) {
        change(id) { ($0.state, $0.progress) = (.waiting, 0) }
    }

    private func hindrance(of job: Job) -> WaitReason? {
        guard let channel = job.channel else { return nil }
        if channels.channel(channel)?.status != .connected { return .signIn }
        return noInternet ? .internet : nil
    }

    static func reason(_ error: any Error) -> String {
        // What went wrong is only in the second part, such as "Disk Full" and "There is not enough available space …".
        if let error = error as? AVError, let more = (error as NSError).localizedFailureReason {
            return "\(error.localizedDescription). \(more)"
        }
        return error.localizedDescription
    }
}
