import SwiftUI

/// The form for posting a channel video. What is filled in is saved by itself.
struct FormPage: View {
    @Environment(AppModel.self) private var model
    @Local private var failure: String?
    let video: Video

    private var channel: Channel? {
        video.owner.channel.flatMap(model.channels.channel)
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
                    if channel?.lastUpload != nil {
                        Text("Settings you haven’t changed follow this channel’s last upload.")
                    }
                }
                if let length = model.pictures.length(of: video), video.kind?.isTooLong(length) == true {
                    Label(
                        "This Short is longer than 3 minutes. You can still post it, but YouTube will treat it as a normal video.",
                        systemImage: "info.circle")
                }
            }
            FormFields(
                video: video,
                values: { (model.library.video(video.id) ?? video).formValues(on: channel) },
                change: { change in
                    do { try model.library.setForm(video.id, change) } catch { failure = error.localizedDescription }
                })
        }
        .formStyle(.grouped)
        .safeAreaInset(edge: .bottom, spacing: 0) { bar }
        .navigationTitle("Post to YouTube")
        .navigationSubtitle(video.name)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button("Back to video", systemImage: "chevron.left") { model.page = .video(video.id) }
                    .help("Back to video")
            }
        }
        .alert("Couldn’t save the YouTube details", because: $failure)
    }

    private var bar: some View {
        let problems = video.formProblems(on: channel)
        return HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                if !problems.isEmpty {
                    ForEach(problems, id: \.self) { Text($0.text) }
                } else if let channel, channel.status == .needsSignIn {
                    Text("You can post now. The upload will wait until you sign in again for “\(channel.name)”.")
                } else {
                    Text("Nitrate saves these details as you go.")
                }
            }
            .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Button("Post") {}
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(true)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(.bar)
    }
}
