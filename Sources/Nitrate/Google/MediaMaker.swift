import AVFoundation

/// A clip or a piece of music that Google is making.
struct MediaJob: Codable, Equatable {
    /// Google's ID of the work.
    let id: String
    let video: UUID
    let name: String
    /// How many seconds of the sound are kept, when it is not all of it.
    let cutTo: Int?
}

/// Has Google make media and saves them in the videos. What Google makes in the background is in `media.json` in the app's
/// data until it is saved, so that it is still fetched after the app was quit.
@MainActor
final class MediaMaker {
    private struct Stored: Codable {
        var jobs: [MediaJob]
    }

    private(set) var jobs: [MediaJob]
    var asksEvery = Duration.seconds(5)
    /// How long the agent waits while Google cannot be asked.
    private let patience = Duration.seconds(60)
    private let google: GoogleAI
    private let library: Library
    private let file: URL

    init(places: Places, google: GoogleAI, library: Library) {
        self.google = google
        self.library = library
        file = places.support.appending(path: "media.json")
        jobs = (try? JSONFile.read(Stored.self, from: file))?.jobs ?? []
    }

    /// Has something made that Google answers with at once. Gives the saved file.
    func make(_ request: MediaRequest, name: String, for video: UUID) async throws -> URL {
        try save(await google.make(request), name: name, to: video)
    }

    /// Has something made that takes Google longer. Gives the saved file.
    func makeInBackground(_ request: MediaRequest, name: String, cutTo: Int? = nil, for video: UUID) async throws -> URL {
        // On its own, so that it goes on when the agent's call breaks off: Google makes it either way.
        try await Task {
            let job = MediaJob(id: try await google.begin(request), video: video, name: name, cutTo: cutTo)
            jobs.append(job)
            write()
            return try await finish(job, for: patience)
        }.value
    }

    /// Goes on with what was still being made when the app ended.
    func resume() {
        jobs.forEach(follow)
    }

    /// Finishes without an agent that waits for it. What Google does not give is dropped without a word.
    private func follow(_ job: MediaJob) {
        Task { _ = try? await finish(job) }
    }

    /// Asks Google for the result until it is there, and saves it. While Google cannot be reached this goes on, but an agent
    /// is told after the time that is given.
    private func finish(_ job: MediaJob, for patience: Duration? = nil) async throws -> URL {
        var answered = ContinuousClock.now
        while true {
            do {
                if let data = try await google.fetch(job.id) {
                    defer { forget(job) }
                    let kept = if let length = job.cutTo { try await Self.cut(data, to: length) } else { data }
                    return try save(kept, name: job.name, to: job.video)
                }
                answered = .now
            } catch let problem as GoogleProblem where problem.refused {
                forget(job)
                throw problem
            } catch let problem as GoogleProblem {
                if let patience, answered.duration(to: .now) > patience {
                    follow(job)
                    throw ToolProblem(
                        message: "\(problem.reason) Google may still be making it. Nitrate goes on asking, and get_video gives "
                            + "the path once it is there.")
                }
            }
            try await Task.sleep(for: asksEvery)
        }
    }

    private func save(_ data: Data, name: String, to video: UUID) throws -> URL {
        guard let ending = data.mediaEnding else {
            throw ToolProblem(message: "Google gave a file in a format that Nitrate does not know. Nothing was saved.")
        }
        return try library.addMedia(data, name: name, ending: ending, to: video)
    }

    private func forget(_ job: MediaJob) {
        jobs.removeAll { $0 == job }
        write()
    }

    /// When the disk is full the work goes on all the same.
    private func write() {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONFile.write(Stored(jobs: jobs), to: file)
    }

    /// The beginning of a sound as a WAV file, faded out over the last half second.
    @concurrent
    private nonisolated static func cut(_ data: Data, to seconds: Int) async throws -> Data {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let (whole, part) = (folder.appending(path: "whole"), folder.appending(path: "part.wav"))
        try data.write(to: whole)

        let sound = try AVAudioFile(forReading: whole)
        let format = sound.processingFormat
        let wanted = AVAudioFrameCount(Double(seconds) * format.sampleRate)
        guard let samples = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: wanted) else { throw AVError(.unknown) }
        try sound.read(into: samples, frameCount: wanted)
        let count = Int(samples.frameLength)
        let fade = min(Int(format.sampleRate / 2), count)
        for channel in UnsafeBufferPointer(start: samples.floatChannelData, count: Int(format.channelCount)) {
            for index in 0..<fade { channel[count - 1 - index] *= Float(index) / Float(fade) }
        }
        let new = try AVAudioFile(
            forWriting: part,
            settings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: format.sampleRate,
                AVNumberOfChannelsKey: format.channelCount, AVLinearPCMBitDepthKey: 16,
            ])
        try new.write(from: samples)
        new.close()
        return try Data(contentsOf: part)
    }
}

extension Library {
    /// Puts a piece of media into the video's `media/`, write-protected. When its name is taken it gets a number.
    func addMedia(_ data: Data, name: String, ending: String, to id: UUID) throws -> URL {
        let folder = try existing(id).folder.appending(path: "media", directoryHint: .isDirectory)
        let disk = FileManager.default
        // It is there as a whole or not at all.
        let unfinished = folder.appending(path: ".\(UUID().uuidString)")
        defer { try? disk.removeItem(at: unfinished) }
        try data.write(to: unfinished)
        try disk.setAttributes([.posixPermissions: 0o444], ofItemAtPath: unfinished.path)
        return try folder.appending(path: "\(name.asFileName.asAddress).\(ending)").withFreeName {
            try disk.moveItem(at: unfinished, to: $0)
        }
    }
}
