import SwiftUI

/// The bar at the left and the chosen page beside it.
struct MainWindow: View {
    let model: AppModel

    var body: some View {
        NavigationSplitView {
            Bar()
                .navigationSplitViewColumnWidth(min: 180, ideal: 210, max: 300)
        } detail: {
            PageView(page: model.page)
        }
        .frame(minWidth: 860, minHeight: 560)
        .environment(model)
    }
}

private struct Bar: View {
    @Environment(AppModel.self) private var model

    private var selection: Binding<Page?> {
        Binding(get: { model.page }, set: { if let page = $0 { model.page = page } })
    }

    var body: some View {
        List(selection: selection) {
            Label("All videos", systemImage: "film.stack").tag(Page.allVideos)
            Label("Other", systemImage: "tray").tag(Page.other)
            Label("Channels", systemImage: "person.2.crop.square.stack").tag(Page.channels)
            Label("Styles", systemImage: "paintpalette").tag(Page.styles)
            Label("Connect an agent", systemImage: "cable.connector").tag(Page.connectAgent)
        }
    }
}

private struct PageView: View {
    let page: Page

    var body: some View {
        switch page {
        case .allVideos: VideoList(owner: nil).navigationTitle("All videos")
        case .other: VideoList(owner: .other).navigationTitle("Other")
        case .channels: Color.clear.navigationTitle("Channels")
        case .styles: StyleList().navigationTitle("Styles")
        case .connectAgent: ConnectAgent().navigationTitle("Connect an agent")
        case .newVideo(let channel): VideoFields(video: nil, channel: channel)
        case .video(let id): VideoFields(video: id)
        case .form, .channel: Color.clear.navigationTitle("")
        }
    }
}
