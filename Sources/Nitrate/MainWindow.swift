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
    @Environment(AppModel.self) private var model
    let page: Page

    var body: some View {
        switch page {
        case .allVideos: List(model.library.videos) { Text($0.name) }.navigationTitle("All videos")
        case .other: Color.clear.navigationTitle("Other")
        case .channels: Color.clear.navigationTitle("Channels")
        case .styles: Color.clear.navigationTitle("Styles")
        case .connectAgent: Color.clear.navigationTitle("Connect an agent")
        case .newVideo: Color.clear.navigationTitle("New video")
        case .video, .form, .channel: Color.clear.navigationTitle("")
        }
    }
}
