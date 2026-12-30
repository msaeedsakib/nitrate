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

/// The saves of a video in its editor: what waits, runs or has failed, and the files that were saved.
struct Saves: View {
    @Environment(AppModel.self) private var model
    /// Why a save could not be tried again.
    @Local private var notStarted: String?
    let video: UUID
    let tallest: Double

    var body: some View {
        let saves = model.line.jobs.filter { $0.video == video && $0.type == .save }
        let files = model.library.video(video)?.saved ?? []
        if !saves.isEmpty || !files.isEmpty {
            JobList(padding: 20, tallest: tallest) {
                ForEach(saves) { save in
                    if save.state == .failed { failed(save) } else { unfinished(save) }
                }
                if !files.isEmpty { SavedFiles(files: files.reversed()) }
            }
            .alert("Couldn’t add the video to the save queue", because: $notStarted)
        }
    }

    private func unfinished(_ save: Job) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(save.state == .waiting ? "Waiting to save" : "Saving")
                if save.state != .waiting {
                    ProgressView(value: save.progress).controlSize(.small).accessibilityLabel("Saving")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .help(save.place?.lastPathComponent ?? "")
            Button("Cancel") { cancel(save) }.controlSize(.small)
        }
    }

    private func failed(_ save: Job) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("Couldn’t save the video", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(save.reason ?? "")
                .foregroundStyle(.secondary)
                .lineLimit(4)
                .fixedSize(horizontal: false, vertical: true)
                .help(save.reason ?? "")
            HStack {
                Button("Try again") {
                    do { try model.line.retry(save.id) } catch { notStarted = error.localizedDescription }
                }
                Button("Dismiss") { cancel(save) }
            }
            .controlSize(.small)
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func cancel(_ save: Job) {
        Task { await model.line.cancel(save.id) }
    }
}

/// Whether the files are still there is looked at when they are shown, when the user comes back to the app, and on a click.
private struct SavedFiles: View {
    @Local private var missing: Set<URL> = []
    let files: [SavedFile]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Saved files").foregroundStyle(.secondary)
            ForEach(files, id: \.place) { file in
                let isMissing = missing.contains(file.place)
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(file.place.lastPathComponent)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(isMissing ? .secondary : .primary)
                        Text(isMissing ? "File not found" : file.date.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .help(file.place.path)
                    if !isMissing {
                        Button { show(file.place) } label: {
                            Label("Show in Finder", systemImage: "magnifyingglass")
                                .labelStyle(.iconOnly)
                                .frame(width: 24, height: 24)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.borderless)
                        .help("Show in Finder")
                    }
                }
            }
        }
        .onChange(of: files, initial: true) { look() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in look() }
    }

    private func show(_ file: URL) {
        look()
        if !missing.contains(file) { Outside.show(file) }
    }

    private func look() {
        missing = Set(files.map(\.place).filter { !FileManager.default.fileExists(atPath: $0.path) })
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
