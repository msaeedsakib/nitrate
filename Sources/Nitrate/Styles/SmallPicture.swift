import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// A picture from disk in the size of a list, or a symbol while there is none.
struct SmallPicture: View {
    @Local private var picture: CGImage?
    let file: URL?
    var symbol = "paintpalette"
    var width = 80.0

    var body: some View {
        ListPicture(picture: picture.map { NSImage(cgImage: $0, size: .zero) }, symbol: symbol, width: width)
            .task(id: file) { picture = await Self.load(file, longest: Int(width * 2)) }
    }

    @concurrent
    nonisolated static func load(_ file: URL?, longest: Int = 160) async -> CGImage? {
        file.flatMap { read($0, longest: longest) }
    }

    /// Nothing when the file is not a picture.
    nonisolated static func read(_ file: URL, longest: Int = 160) -> CGImage? {
        CGImageSourceCreateWithURL(file as CFURL, nil).flatMap { read($0, longest: longest) }
    }

    nonisolated static func read(_ source: CGImageSource, longest: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(
            source, 0,
            [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: longest,
            ] as CFDictionary)
    }
}

extension CGImage {
    /// The bytes of a file with the picture.
    func file(as type: UTType) throws -> Data {
        let data = NSMutableData()
        guard let file = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(file, self, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(file) else { throw CocoaError(.fileWriteUnknown) }
        return data as Data
    }
}
