import SwiftUI

/// A line of a list. A click on it opens it, and its menu is at the right end and under the right mouse button.
struct Row<Content: View, Items: View>: View {
    @Local private var pointed = false
    let name: String
    let open: (() -> Void)?
    @ViewBuilder let content: Content
    @ViewBuilder let menu: Items

    var body: some View {
        HStack(spacing: 8) {
            if let open {
                Button(action: open) { line }.buttonStyle(.plain)
            } else {
                line
            }
            Menu(name, systemImage: "ellipsis") { menu }
                .labelStyle(.iconOnly)
                .menuStyle(.button)
                .buttonStyle(.borderless)
                .menuIndicator(.hidden)
                .fixedSize()
        }
        .padding(.trailing, 8)
        .background(.primary.opacity(pointed && open != nil ? 0.05 : 0), in: .rect(cornerRadius: 8))
        .onHover { pointed = $0 }
        .contextMenu { menu }
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets())
    }

    private var line: some View {
        HStack(spacing: 12) { content }
            .lineLimit(1)
            .padding(8)
            .contentShape(.rect)
    }
}

struct ListPicture: View {
    let picture: NSImage?
    let symbol: String
    var width = 80.0

    var body: some View {
        ZStack {
            Rectangle().fill(.quaternary)
            if let picture {
                Image(nsImage: picture).resizable().scaledToFit()
            } else {
                Image(systemName: symbol).font(.title3).foregroundStyle(.secondary)
            }
        }
        .frame(width: width, height: width * 9 / 16)
        .clipShape(.rect(cornerRadius: 6))
        .accessibilityHidden(true)
    }
}
