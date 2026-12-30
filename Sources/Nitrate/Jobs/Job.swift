import Foundation

enum JobType: String, Codable, Sendable {
    case save, upload
}

enum JobState: String, Codable, Sendable {
    case waiting, making, uploading, failed, done
}

/// What an upload needs before it can start or go on, besides its turn.
enum WaitReason: String, Codable, Sendable {
    case internet, signIn
}

/// Something that is done with a video as it was when the user or an agent asked for it.
struct Job: Hashable, Codable, Identifiable, Sendable {
    var id = UUID()
    var type: JobType
    var video: UUID
    /// The video's name when the job was added.
    var name = ""
    /// The number of the version that the job has a clone of.
    var version = 0
    /// Where the file of a save goes, and once it is made, where it is.
    var place: URL?
    /// Whether a file that is already there stays and this one gets a number.
    var keepsExisting = false
    var state = JobState.waiting
    /// The share of the present step that is done, from 0 to 1.
    var progress = 0.0
    var reason: String?
    /// What an upload sends to YouTube with the video.
    var form: FormValues?
    /// The ID of the channel an upload goes to.
    var channel: String?
    /// The code of the language the channel's identity had, when there was one.
    var language: String?
    /// The address at YouTube that takes the file.
    var address: URL?
    /// The size of the file in bytes, once there is an address.
    var size: Int64?
    /// How many bytes of the file YouTube has.
    var sent: Int64?
    var waitsFor: WaitReason?
    var added = Date.now

    var isUnfinished: Bool { state != .failed && state != .done }
}

enum JobOutcome: Equatable, Sendable {
    /// The job as it was at its end.
    case done(Job)
    /// Why it failed.
    case failed(String)
    case cancelled
}

/// What a type of job does when its turn comes. An error it throws makes the job fail.
@MainActor
protocol JobStep {
    func run(_ job: Job, line: JobLine) async throws
}

struct SaveStep: JobStep {
    func run(_ job: Job, line: JobLine) async throws {
        guard let place = job.place else { return }
        let made = try await VideoFile.make(
            folder: line.version(of: job), to: place, id: job.id, keepsExisting: job.keepsExisting
        ) { line.show($0, of: job.id) }
        line.change(job.id) { $0.place = made }
        // The file is there, whatever happens to the video's folder.
        try? line.library.update(job.video) {
            $0.saved.removeAll { $0.place == made }
            $0.saved.append(SavedFile(place: made))
            if $0.owner == .other { $0.status = .saved }
        }
    }
}
