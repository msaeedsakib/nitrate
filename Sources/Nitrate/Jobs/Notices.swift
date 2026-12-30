import AppKit

/// Tells the user how a job has ended while another app is in front.
@MainActor
enum Notices {
    static func post(_ job: Job, outcome: JobOutcome, model: AppModel) {
        guard !NSApp.isActive else { return }
        let name = model.library.video(job.video)?.name ?? job.name
        switch (job.type, outcome) {
        case (.save, .done):
            Outside.notify(title: "Saved “\(name)”", text: "Your MP4 file is ready.", opens: .video(job.video))
        case (.save, .failed(let reason)):
            Outside.notify(title: "Couldn’t save “\(name)”", text: reason, opens: .video(job.video))
        case (_, .cancelled), (.upload, _): break
        }
    }
}
