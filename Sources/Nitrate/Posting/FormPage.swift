import SwiftUI

/// The form for posting a channel video. What is filled in is saved by itself. That of a posted video shows what is on YouTube,
/// and what is changed goes there with a button.
struct FormPage: View {
    @Environment(AppModel.self) private var model
    @Local private var failure: String?
    /// Why no upload was added to the line.
    @Local private var notPosted: String?
    let video: Video
    /// Whether this is the form for posting a posted video again.
    var isAgain = false

    private var channel: Channel? {
        video.owner.channel.flatMap(model.channels.channel)
    }

    private var upload: Job? {
        model.line.jobs.first { $0.video == video.id && $0.type == .upload }
    }

    /// Whether the page shows what is on YouTube.
    private var isPosted: Bool { !isAgain && !video.posts.isEmpty }

    /// Nothing for a moment after the page was opened too.
    private var posted: PostedForm? {
        isPosted && model.postedForm?.video == video.id ? model.postedForm : nil
    }

    /// Whether nothing can be changed at this moment.
    private var isLocked: Bool {
        guard isPosted else { return upload?.isUnfinished == true }
        return posted?.remote == nil || posted?.isSending == true || channel?.status != .connected
    }

    /// YouTube is read again when it changes.
    private struct Shown: Hashable {
        let isPosted: Bool
        let post: String?
        let status: ChannelStatus?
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
                    if isAgain {
                        Text("This upload will have its own YouTube link. Earlier posts won’t change.")
                    } else if !isPosted, channel?.lastUpload != nil {
                        Text("Settings you haven’t changed follow this channel’s last upload.")
                    }
                }
                if let length = model.pictures.length(of: video), video.kind?.isTooLong(length) == true {
                    Label(
                        "This Short is longer than 3 minutes. You can still post it, but YouTube will treat it as a normal video.",
                        systemImage: "info.circle")
                }
            }
            if isPosted { PostLinks(video: video) }
            if let posted, video.posts.count > 1 {
                Section {
                    Picker("Video link", selection: picked(in: posted)) {
                        ForEach(video.posts.reversed()) { Text($0.link.absoluteString).tag($0.id) }
                    }
                }
            }
            FormFields(
                video: video, posted: posted, values: values,
                change: { change in
                    if isPosted { posted?.change(change) } else { set(change) }
                }
            )
            .disabled(isLocked)
        }
        .formStyle(.grouped)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            bar
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .background(.bar)
        }
        .task(id: Shown(isPosted: isPosted, post: posted?.post?.id ?? video.posts.last?.id, status: channel?.status)) {
            guard isPosted else { return }
            let form = posted ?? PostedForm(video: video.id, editor: model.postEditor)
            model.postedForm = form
            if channel?.status == .connected { await form.read() }
        }
        .navigationTitle(isAgain ? "Post again" : isPosted ? "YouTube details" : "Post to YouTube")
        .navigationSubtitle(video.name)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                let title = isAgain ? "Back to posts" : "Back to video"
                Button(title, systemImage: "chevron.left") { model.page = isAgain ? .form(video.id) : .video(video.id) }
                    .help(title)
            }
        }
        .alert("Couldn’t save the YouTube details", because: $failure)
        .alert("Couldn’t add the video to the upload queue", because: $notPosted)
    }

    private func values() -> FormValues {
        if isPosted { return posted?.values ?? video.posts.last?.values ?? FormValues() }
        return (model.library.video(video.id) ?? video).formValues(on: channel)
    }

    private func set(_ change: (inout Form) -> Void) {
        do {
            try model.library.setForm(video.id, change)
        } catch {
            // A field that is left sets once more what it shows, also when the upload has just begun.
            var changed = model.library.video(video.id) ?? video
            changed.form = changed.startedForm
            change(&changed.form)
            if changed.formValues(on: channel) != values() { failure = error.localizedDescription }
        }
    }

    private func picked(in form: PostedForm) -> Binding<String> {
        Binding(
            get: { form.post?.id ?? "" }, set: { post in Task { if await model.mayLeave() { form.pick(post) } } })
    }

    @ViewBuilder private var bar: some View {
        if isPosted {
            SendBar(form: posted, channel: channel, isLocked: isLocked) { model.page = .again(video.id) }
        } else if let upload, upload.isUnfinished {
            UploadProgress(upload: upload)
        } else {
            postBar
        }
    }

    private var postBar: some View {
        let problems = model.line.problems(of: video, with: values())
        let title = isAgain ? "Post again" : "Post"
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
            Button(upload == nil ? title : "Try again", action: post)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .help(upload == nil ? title : "Try again with the video and details as they are now.")
                .disabled(!problems.isEmpty)
        }
    }

    private func post() {
        do { try model.line.upload(video.id, form: values()) } catch { notPosted = error.localizedDescription }
    }
}

/// Sends what was changed of a posted video, and says why that is not possible or how it went.
private struct SendBar: View {
    let form: PostedForm?
    let channel: Channel?
    let isLocked: Bool
    let postAgain: () -> Void

    var body: some View {
        let problems = form?.problems ?? []
        HStack(spacing: 16) {
            state(problems).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Button("Post again…", action: postAgain).controlSize(.large)
            Button("Send changes to YouTube") { form?.send() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(isLocked || form?.isChanged != true || !problems.isEmpty)
        }
    }

    @ViewBuilder private func state(_ problems: [FormProblem]) -> some View {
        if channel?.status == .needsSignIn {
            warning("Sign in again to “\(channel?.name ?? "")” to change this post on YouTube.")
        } else if channel?.status != .connected {
            warning("This channel was removed. Reconnect “\(channel?.name ?? "")” to change this post on YouTube.")
        } else if form?.isSending == true {
            Text("Sending changes to YouTube")
        } else if let notRead = form?.notRead {
            warning(notRead)
        } else if form?.remote == nil {
            if form?.post?.deleted == true, form?.isReading == false {
                warning("This video is no longer on YouTube. You can post it again with a new link.")
            } else {
                Text("Getting the latest details from YouTube")
            }
        } else if let notSent = form?.notSent {
            warning(notSent)
        } else if !problems.isEmpty {
            VStack(alignment: .leading, spacing: 3) { ForEach(problems, id: \.self) { Text($0.text) } }
        } else if form?.wasSent == true {
            Label("Changes sent to YouTube", systemImage: "checkmark.circle.fill")
        } else if form?.isChanged != true {
            Text("There are no changes to send.")
        }
    }

    private func warning(_ text: String) -> some View {
        Label {
            Text(text).lineLimit(6).help(text)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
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
