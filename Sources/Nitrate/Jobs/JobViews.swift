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
                            Text(sentence(for: job))
                            ProgressView(value: job.progress).controlSize(.small)
                        }
                    }
                }
                ForEach(unfinished.filter { $0.state == .waiting }) { job in
                    link(to: job) { Text(sentence(for: job)).foregroundStyle(.secondary) }
                }
            }
        }
    }

    /// The video can have got another name since.
    private func name(of job: Job) -> String {
        model.library.video(job.video)?.name ?? job.name
    }

    private func sentence(for job: Job) -> String {
        let name = name(of: job)
        switch job.waitsFor {
        case .internet: return "“\(name)” is waiting for an internet connection"
        case .signIn: return "“\(name)” is waiting for you to sign in to “\(model.channelName(of: job))”"
        case nil: break
        }
        return switch (job.type, job.state) {
        case (.save, .waiting): "“\(name)” is waiting to save"
        case (.save, _): "Saving “\(name)”"
        case (.upload, .waiting): "“\(name)” is waiting to upload"
        case (.upload, .making): "Making “\(name)” for YouTube"
        case (.upload, _): "Uploading “\(name)”"
        }
    }

    private func link(to job: Job, @ViewBuilder label: () -> some View) -> some View {
        Button { model.page = .video(job.video) } label: {
            label()
                // What it waits for stands at the end of a longer sentence.
                .lineLimit(job.waitsFor == nil ? 2 : 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(name(of: job))
    }
}

/// The jobs of a video in its editor: what waits, runs or has failed, what its posts still miss on YouTube, and the files that
/// were saved.
struct VideoJobs: View {
    @Environment(AppModel.self) private var model
    /// Why a save or an upload could not be tried again.
    @Local private var notSaved: String?
    @Local private var notPosted: String?
    let video: Video
    let tallest: Double

    var body: some View {
        let jobs = model.line.jobs.filter { $0.video == video.id }
        let files = video.saved
        let posts = video.posts.filter {
            !$0.deleted && (!$0.undone.isEmpty || !model.followUps.waiting(for: $0.id).isEmpty)
        }
        if !jobs.isEmpty || !posts.isEmpty || !files.isEmpty {
            JobList(padding: 20, tallest: tallest) {
                ForEach(jobs) { job in
                    if job.state == .failed { failed(job) } else { unfinished(job) }
                }
                ForEach(posts.reversed()) { MissingParts(video: video, post: $0) }
                if !files.isEmpty { SavedFiles(files: files.reversed()) }
            }
            .alert("Couldn’t add the video to the save queue", because: $notSaved)
            .alert("Couldn’t add the video to the upload queue", because: $notPosted)
        }
    }

    private func unfinished(_ job: Job) -> some View {
        let title = model.title(of: job)
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                if job.state != .waiting {
                    ProgressView(value: job.progress).controlSize(.small).accessibilityLabel(title)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .help(job.place?.lastPathComponent ?? "")
            Button("Cancel") { cancel(job) }
                .controlSize(.small)
                .help(job.type == .save ? "Cancel" : "Cancel upload")
        }
    }

    private func failed(_ job: Job) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(model.title(of: job), systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(job.reason ?? "")
                .foregroundStyle(.secondary)
                .lineLimit(4)
                .fixedSize(horizontal: false, vertical: true)
                .help(job.reason ?? "")
            HStack {
                Button("Try again") { retry(job) }
                    .help(job.type == .save ? "Try again" : "Try again with the video and details as they are now.")
                Button("Dismiss") { cancel(job) }
            }
            .controlSize(.small)
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func retry(_ job: Job) {
        do {
            try model.line.retry(job.id)
        } catch {
            if job.type == .save { notSaved = error.localizedDescription } else { notPosted = error.localizedDescription }
        }
    }

    private func cancel(_ job: Job) {
        Task { await model.line.cancel(job.id) }
    }
}

extension AppModel {
    fileprivate func channelName(of job: Job) -> String {
        job.channel.map { channels.name(of: .channel($0)) } ?? ""
    }

    /// How far a job is, beside its video.
    func title(of job: Job) -> String {
        switch job.waitsFor {
        case .internet: return "Waiting for an internet connection"
        case .signIn: return "Waiting for you to sign in to “\(channelName(of: job))”"
        case nil: break
        }
        return switch (job.type, job.state) {
        case (.save, .waiting): "Waiting to save"
        case (.save, .failed): "Couldn’t save the video"
        case (.save, _): "Saving"
        case (.upload, .waiting): "Waiting to upload"
        case (.upload, .making): "Making the video file"
        case (.upload, .failed): "Upload failed"
        case (.upload, _): "Uploading"
        }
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
