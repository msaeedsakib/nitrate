import SwiftUI

/// The form for posting a channel video. What is filled in is saved by itself.
struct FormPage: View {
    @Environment(AppModel.self) private var model
    @Local private var failure: String?
    /// Why no upload was added to the line.
    @Local private var notPosted: String?
    let video: Video

    private var channel: Channel? {
        video.owner.channel.flatMap(model.channels.channel)
    }

    private var upload: Job? {
        model.line.jobs.first { $0.video == video.id && $0.type == .upload }
    }

    /// What the last upload was sent with, once it is posted.
    private var posted: Post? {
        upload == nil ? video.posts.last : nil
    }

    var body: some View {
        SwiftUI.Form {
            Section {
                LabeledContent {
                    HStack(spacing: 6) {
                        if let channel { ChannelPicture(channel: channel, size: 20) }
                        Text(model.channels.name(of: video.owner))
                        if let channel, channel.status == .needsSignIn {
                            NeedsSignIn(channel: channel).labelStyle(.iconOnly)
                            Button("Sign in again…") { Task { await model.connectChannel(again: channel) } }
                        }
                    }
                } label: {
                    Text("Channel")
                    if posted == nil, channel?.lastUpload != nil {
                        Text("Settings you haven’t changed follow this channel’s last upload.")
                    }
                }
                if let post = video.posts.last { PostLink(post: post) }
                if let length = model.pictures.length(of: video), video.kind?.isTooLong(length) == true {
                    Label(
                        "This Short is longer than 3 minutes. You can still post it, but YouTube will treat it as a normal video.",
                        systemImage: "info.circle")
                }
            }
            FormFields(
                video: video, values: values,
                change: { change in
                    do { try model.library.setForm(video.id, change) } catch { failure = error.localizedDescription }
                }
            )
            .disabled(posted != nil || upload?.isUnfinished == true)
        }
        .formStyle(.grouped)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if posted == nil {
                bar
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .background(.bar)
            }
        }
        .navigationTitle(posted == nil ? "Post to YouTube" : "YouTube details")
        .navigationSubtitle(video.name)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button("Back to video", systemImage: "chevron.left") { model.page = .video(video.id) }
                    .help("Back to video")
            }
        }
        .alert("Couldn’t save the YouTube details", because: $failure)
        .alert("Couldn’t add the video to the upload queue", because: $notPosted)
    }

    private func values() -> FormValues {
        posted?.values ?? (model.library.video(video.id) ?? video).formValues(on: channel)
    }

    @ViewBuilder private var bar: some View {
        if let upload, upload.isUnfinished { UploadProgress(upload: upload) } else { postBar }
    }

    private var postBar: some View {
        let problems = model.line.problems(of: video, with: values())
        return HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                if let upload {
                    Label(model.title(of: upload), systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(upload.reason ?? "").lineLimit(4).help(upload.reason ?? "")
                }
                if !problems.isEmpty {
                    ForEach(problems, id: \.self) { Text($0.text) }
                } else if let channel, channel.status == .needsSignIn {
                    Text("You can post now. The upload will wait until you sign in again for “\(channel.name)”.")
                } else if upload == nil {
                    Text("Nitrate saves these details as you go.")
                }
            }
            .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            if let upload {
                Button("Dismiss") { Task { await model.line.cancel(upload.id) } }.controlSize(.large)
            }
            Button(upload == nil ? "Post" : "Try again", action: post)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .help(upload == nil ? "Post" : "Try again with the video and details as they are now.")
                .disabled(!problems.isEmpty)
        }
    }

    private func post() {
        do { try model.line.upload(video.id, form: values()) } catch { notPosted = error.localizedDescription }
    }
}

/// How far an upload is, with a way to cancel it.
private struct UploadProgress: View {
    @Environment(AppModel.self) private var model
    let upload: Job

    var body: some View {
        let title = model.title(of: upload)
        HStack(spacing: 24) {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(title)
                    Spacer()
                    if upload.state != .waiting {
                        Text("\(Int((upload.progress * 100).rounded()))%").monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                if upload.state != .waiting { ProgressView(value: upload.progress).accessibilityLabel(title) }
                Text(
                    "Cancel the upload to change these details. You can keep editing the video, but those edits won’t be in this upload."
                )
                .font(.callout)
                .foregroundStyle(.secondary)
            }
            Button("Cancel upload") { Task { await model.line.cancel(upload.id) } }.controlSize(.large)
        }
    }
}

/// Where a post is on YouTube, when it was posted and when it goes public.
private struct PostLink: View {
    let post: Post

    var body: some View {
        LabeledContent {
            Text(post.link.absoluteString).textSelection(.enabled)
        } label: {
            Text("Posted on \(post.posted.formatted(date: .abbreviated, time: .shortened))")
            if let date = post.values.when.date, date > .now {
                Text("Goes public on \(date.formatted(date: .abbreviated, time: .shortened))")
            }
        }
    }
}
