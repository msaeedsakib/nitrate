import Foundation

/// Makes the video file, sends it to YouTube and writes down the post. After an interruption it goes on where it was.
struct UploadStep: JobStep {
    let youtube: YouTube
    /// YouTube takes only multiples of 256 KB, except for the last part.
    var partSize = 8 << 20
    /// How long it waits each time before it tries again what YouTube could not do.
    var pauses = [1, 2, 4, 8, 16].map { Duration.seconds($0) }

    /// Where the file is until YouTube has it.
    static func file(of job: Job, in line: JobLine) -> URL {
        line.folder(of: job).appending(path: "upload.mp4")
    }

    func run(_ job: Job, line: JobLine) async throws {
        guard let form = job.form, let channel = job.channel else { return }
        let file = Self.file(of: job, in: line)
        // Until it is complete it has another name.
        if !FileManager.default.fileExists(atPath: file.path) {
            do {
                _ = try await VideoFile.make(folder: line.version(of: job), to: file, id: job.id) { line.show($0, of: job.id) }
            } catch {
                throw NotMade(reason: JobLine.reason(error))
            }
        }
        line.change(job.id) { ($0.state, $0.progress) = (.uploading, 0) }
        let id = try await send(file, form, for: channel, job, line)
        // When it was cancelled while YouTube was answering, the line has the video deleted there.
        try Task.checkCancellation()
        try line.library.update(job.video) {
            // The post is there already when the app ended right after it was written.
            if !$0.posts.contains(where: { $0.id == id }) { $0.posts.append(Post(id: id, channel: channel, values: form)) }
            $0.status = .posted
            $0.form = Form()
        }
        try? line.channels.update(channel) { $0.lastUpload = form }
        line.posted(job, id)
    }

    /// Gives the ID of the video on YouTube.
    private func send(
        _ file: URL, _ form: FormValues, for channel: String, _ job: Job, _ line: JobLine
    ) async throws -> String {
        let size = Int64(try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
        var address = job.address
        // Nothing while YouTube has to be asked how much it has.
        var sent: Int64?
        var most: Int64 = 0
        var failures = 0
        while true {
            try Task.checkCancellation()
            do {
                guard let upload = address else {
                    let new = try await youtube.startUpload(form, language: job.language, size: size, for: channel)
                    line.change(job.id) { ($0.address, $0.size, $0.sent) = (new, size, 0) }
                    (address, sent) = (new, 0)
                    continue
                }
                let part = if let sent { try await Self.read(partSize, of: file, from: sent) } else { Data() }
                switch try await youtube.send(part, from: sent ?? 0, of: size, to: upload, for: channel) {
                case .whole(let id): return id
                case .part(let arrived):
                    sent = arrived
                    if arrived > most { (most, failures) = (arrived, 0) }
                    line.change(job.id) { $0.sent = arrived }
                    line.show(Double(arrived) / Double(size), of: job.id)
                }
            } catch let problem as YouTubeProblem
                where failures < pauses.count && (problem.isGooglesFault || address != nil && problem.isGone)
            {
                // YouTube no longer knows the address, so the upload starts from the beginning.
                if problem.isGone { address = nil }
                sent = nil
                try await Task.sleep(for: pauses[failures])
                failures += 1
            }
        }
    }

    @concurrent
    private nonisolated static func read(_ count: Int, of file: URL, from start: Int64) async throws -> Data {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        try handle.seek(toOffset: UInt64(start))
        return try handle.read(upToCount: count) ?? Data()
    }

    private struct NotMade: LocalizedError {
        let reason: String
        var errorDescription: String? { "Couldn’t make the video file. \(reason)" }
    }
}
