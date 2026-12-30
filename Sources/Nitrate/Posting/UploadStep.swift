import Foundation

/// Makes the video file, sends it to YouTube and writes down the post.
struct UploadStep: JobStep {
    let youtube: YouTube
    /// YouTube takes only multiples of 256 KB, except for the last part.
    var partSize = 8 << 20

    /// Where the file is until YouTube has it.
    static func file(of job: Job, in line: JobLine) -> URL {
        line.folder(of: job).appending(path: "upload.mp4")
    }

    func run(_ job: Job, line: JobLine) async throws {
        guard let form = job.form, let channel = job.channel else { return }
        let file = Self.file(of: job, in: line)
        do {
            _ = try await VideoFile.make(folder: line.version(of: job), to: file, id: job.id) { line.show($0, of: job.id) }
        } catch {
            throw NotMade(reason: JobLine.reason(error))
        }
        line.change(job.id) { ($0.state, $0.progress) = (.uploading, 0) }
        let id = try await send(file, form, for: channel, job, line)
        try line.library.update(job.video) {
            $0.posts.append(Post(id: id, channel: channel, values: form))
            $0.status = .posted
            $0.form = Form()
        }
        try? line.channels.update(channel) { $0.lastUpload = form }
    }

    /// Gives the ID of the video on YouTube.
    private func send(
        _ file: URL, _ form: FormValues, for channel: String, _ job: Job, _ line: JobLine
    ) async throws -> String {
        let size = Int64(try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
        let address = try await youtube.startUpload(form, language: job.language, size: size, for: channel)
        line.change(job.id) { ($0.address, $0.sent) = (address, 0) }
        var sent: Int64 = 0
        while true {
            try Task.checkCancellation()
            let part = try await Self.read(partSize, of: file, from: sent)
            switch try await youtube.send(part, from: sent, of: size, to: address, for: channel) {
            case .whole(let id): return id
            case .part(let arrived): sent = arrived
            }
            line.change(job.id) { $0.sent = sent }
            line.show(Double(sent) / Double(size), of: job.id)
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
