import Foundation

extension String {
    /// Without what the name of a file or folder cannot have.
    var asFileName: String { replacing(/^\.|[\/:]/, with: "-") }

    /// Pages use the names of files as addresses, where these characters mean something else.
    var asAddress: String { replacing(/[%#?]/, with: "-") }
}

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
