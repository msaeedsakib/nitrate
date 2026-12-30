import ImageIO
import SwiftUI

/// A picture from disk in the size of a list, or a symbol while there is none.
struct SmallPicture: View {
    @Local private var picture: CGImage?
    let file: URL?
    var symbol = "paintpalette"
    var width = 80.0

    var body: some View {
        Thumbnail(picture: picture.map { NSImage(cgImage: $0, size: .zero) }, symbol: symbol, width: width)
            .task(id: file) { picture = await Self.load(file) }
    }

    @concurrent
    private nonisolated static func load(_ file: URL?) async -> CGImage? {
        file.flatMap(read)
    }

    /// Nothing when the file is not a picture.
    nonisolated static func read(_ file: URL) -> CGImage? {
        CGImageSourceCreateWithURL(file as CFURL, nil).flatMap {
            CGImageSourceCreateThumbnailAtIndex(
                $0, 0,
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 160,
                ] as CFDictionary)
        }
    }
}
