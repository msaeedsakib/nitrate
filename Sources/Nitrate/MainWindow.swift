import SwiftUI

/// The bar at the left and the chosen page beside it.
struct MainWindow: View {
    @Bindable var model: AppModel

    var body: some View {
        NavigationSplitView {
            Bar()
                .navigationSplitViewColumnWidth(min: 180, ideal: 210, max: 300)
        } detail: {
            PageView(page: model.page)
        }
        .frame(minWidth: 860, minHeight: 560)
        .alert("Couldn’t save your changes", because: $model.notSaved)
        .alert("Couldn’t connect the channel", because: $model.notConnected)
        .alert(
            model.signedIn ?? "",
            isPresented: Binding(get: { model.signedIn != nil }, set: { if !$0 { model.signedIn = nil } })
        ) {}
        .alert(
            model.leavesToUpdate ? "Discard unsent changes and update Nitrate?" : "Discard unsent changes?",
            isPresented: Binding(get: { model.asksToLeave }, set: { _ in })
        ) {
            Button(model.leavesToUpdate ? "Discard changes and update" : "Discard changes", role: .destructive) {
                model.leave(true)
            }
            Button(model.leavesToUpdate ? "Cancel update" : "Keep editing", role: .cancel) { model.leave(false) }
        } message: {
            let name = (model.postedForm?.video).flatMap(model.library.video)?.name ?? ""
            Text("You’ll lose the changes you haven’t sent to YouTube for “\(name)”.")
        }
        .sheet(isPresented: Binding(get: { model.channels.isConnecting }, set: { _ in })) {
            WaitingForGoogle(channels: model.channels)
        }
        .environment(model)
    }
}

private struct Bar: View {
    @Environment(AppModel.self) private var model

    private var selection: Binding<Page?> {
        Binding(get: { model.askedPage ?? model.page }, set: { if let page = $0 { model.page = page } })
    }

    var body: some View {
        List(selection: selection) {
            Label("All videos", systemImage: "film.stack").tag(Page.allVideos)
            ForEach(model.channels.present) { channel in
                HStack {
                    Label {
                        Text(channel.name)
                    } icon: {
                        ChannelPicture(channel: channel, size: 18)
                    }
                    if channel.status == .needsSignIn {
                        Spacer()
                        NeedsSignIn(channel: channel).labelStyle(.iconOnly)
                    }
                }
                .lineLimit(1)
                .tag(Page.channel(channel.id))
            }
            Label("Other", systemImage: "tray").tag(Page.other)
            Label("Channels", systemImage: "person.2.crop.square.stack").tag(Page.channels)
            Label("Styles", systemImage: "paintpalette").tag(Page.styles)
            Label("Connect an agent", systemImage: "cable.connector").tag(Page.connectAgent)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { LineInBar() }
    }
}

/// The step from a video back to the list.
struct BackToVideos: ToolbarContent {
    @Environment(AppModel.self) private var model

    var body: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button("Back to videos", systemImage: "chevron.left") { model.page = .allVideos }
        }
    }
}

private struct PageView: View {
    @Environment(AppModel.self) private var model
    let page: Page

    var body: some View {
        switch page {
        case .allVideos: VideoList(owner: nil).navigationTitle("All videos")
        case .other: VideoList(owner: .other).navigationTitle("Other")
        case .channels: ChannelList().navigationTitle("Channels")
        case .styles: StyleList().navigationTitle("Styles")
        case .connectAgent: ConnectAgent().navigationTitle("Connect an agent")
        case .newVideo(let channel): VideoFields(video: nil, channel: channel)
        case .video(let id):
            if let video = model.library.video(id), video.current != nil {
                EditorPage(video: video).id(id)
            } else {
                VideoFields(video: id)
            }
        case .channel(let id):
            if let channel = model.channels.channel(id) { ChannelPage(channel: channel).id(id) }
        case .form(let id):
            if let video = model.library.video(id) { FormPage(video: video).id(id) }
        case .again(let id):
            if let video = model.library.video(id) { FormPage(video: video, isAgain: true).id(id) }
        }
    }
}
