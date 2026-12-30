import SwiftUI

/// What runs and what waits, at the bottom of the bar. Without jobs nothing is there.
struct LineInBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let unfinished = model.line.jobs.filter(\.isUnfinished)
        if !unfinished.isEmpty {
            JobList(padding: 16, tallest: 200) {
                ForEach(unfinished.filter { $0.state != .waiting }) { job in
                    link(to: job) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Saving “\(name(of: job))”")
                            ProgressView(value: job.progress).controlSize(.small)
                        }
                    }
                }
                ForEach(unfinished.filter { $0.state == .waiting }) { job in
                    link(to: job) { Text("“\(name(of: job))” is waiting to save").foregroundStyle(.secondary) }
                }
            }
        }
    }

    /// The video can have got another name since.
    private func name(of job: Job) -> String {
        model.library.video(job.video)?.name ?? job.name
    }

    private func link(to job: Job, @ViewBuilder label: () -> some View) -> some View {
        Button { model.page = .video(job.video) } label: {
            label()
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(name(of: job))
    }
}

/// The saves of a video that wait or run, in its editor.
struct RunningSaves: View {
    @Environment(AppModel.self) private var model
    let video: UUID

    var body: some View {
        let saves = model.line.running(for: video).filter { $0.type == .save }
        if !saves.isEmpty {
            JobList(padding: 20, tallest: 120) {
                ForEach(saves) { save in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(save.state == .waiting ? "Waiting to save" : "Saving")
                            if save.state != .waiting {
                                ProgressView(value: save.progress).controlSize(.small).accessibilityLabel("Saving")
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .help(save.place?.lastPathComponent ?? "")
                        Button("Cancel") { Task { await model.line.cancel(save.id) } }.controlSize(.small)
                    }
                }
            }
        }
    }
}

/// Jobs below each other under a line. It is as high as they are, and scrolls when they are higher than `tallest`.
private struct JobList<Jobs: View>: View {
    @Local private var height = 0.0
    let padding: Double
    let tallest: Double
    @ViewBuilder let jobs: Jobs

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 10) { jobs }
                    .font(.callout)
                    .padding(.horizontal, padding)
                    .padding(.vertical, 12)
                    .onGeometryChange(for: CGFloat.self, of: \.size.height) { height = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: min(height, tallest))
        }
    }
}
