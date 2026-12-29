import CoreServices
import Foundation

/// Tells when something directly in a folder, or directly in one of its folders, appears, goes or changes.
@MainActor
final class FolderWatch {
    private let depth: Int
    private let changed: () -> Void
    private var stream: FSEventStreamRef?

    init(_ folder: URL, changed: @escaping () -> Void) {
        // The events carry real paths, without links.
        let path = (try? folder.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath) ?? folder.path
        depth = Self.depth(of: path)
        self.changed = changed

        var context = FSEventStreamContext()
        context.info = Unmanaged.passUnretained(self).toOpaque()
        stream = FSEventStreamCreate(
            nil,
            { _, info, _, paths, _, _ in
                let watch = Unmanaged<FolderWatch>.fromOpaque(info!).takeUnretainedValue()
                let paths = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as! [String]
                MainActor.assumeIsolated { watch.follow(paths) }
            },
            &context, [path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.2,
            FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagWatchRoot))
        guard let stream else { return }
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
    }

    isolated deinit {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }

    /// Each path is a folder in which something changed.
    private func follow(_ paths: [String]) {
        if paths.contains(where: { Self.depth(of: $0) <= depth + 1 }) { changed() }
    }

    private static func depth(of path: String) -> Int {
        path.split(separator: "/").count
    }
}
