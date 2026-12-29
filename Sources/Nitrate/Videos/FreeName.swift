import Foundation

extension URL {
    /// Puts something here, or, when the name is taken, under the first free one with a number at the end. Gives back where
    /// it is.
    func withFreeName(_ put: (URL) throws -> Void) throws -> URL {
        let ending = pathExtension.isEmpty ? "" : ".\(pathExtension)"
        let name = deletingPathExtension().lastPathComponent
        var place = self
        var number = 2
        while true {
            do {
                try put(place)
                return place
            } catch CocoaError.fileWriteFileExists {
                place = deletingLastPathComponent().appending(path: "\(name) \(number)\(ending)")
                number += 1
            }
        }
    }
}
