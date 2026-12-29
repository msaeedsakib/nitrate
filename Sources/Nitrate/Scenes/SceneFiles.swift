import UniformTypeIdentifiers
import WebKit

/// Answers `scene://video/<path>` with the files of a version's folder and the app's own page.
@MainActor
final class SceneFiles: NSObject, WKURLSchemeHandler {
    static let policy = "default-src scene: data: blob: 'unsafe-inline' 'unsafe-eval'"

    /// Gets the path of every file that could not be given.
    var failed: (String) -> Void = { _ in }

    private let folder: URL
    private var answers: [ObjectIdentifier: Task<Void, Never>] = [:]

    init(folder: URL) {
        self.folder = folder
    }

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        let id = ObjectIdentifier(task)
        answers[id] = Task {
            await answer(task)
            if !Task.isCancelled { answers[id] = nil }
        }
    }

    /// WebKit crashes the app when a stopped task gets anything more.
    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {
        answers.removeValue(forKey: ObjectIdentifier(task))?.cancel()
    }

    private func answer(_ task: any WKURLSchemeTask) async {
        guard let url = task.request.url else { return }
        let path = url.path(percentEncoded: false)
        do {
            let own = path == Resources.ownPage ? Resources.own : nil
            guard url.host() == "video", let file = own ?? VersionFolder.file(path, in: folder) else {
                throw URLError(.noPermissionsToReadFile)
            }
            let size = try Self.size(of: file)
            let asked = task.request.value(forHTTPHeaderField: "Range")
            let part = asked.flatMap { Self.part($0, of: size) }
            let bytes = part ?? 0..<size
            var headers = [
                "Content-Type": Self.type(of: file), "Content-Length": "\(bytes.count)", "Accept-Ranges": "bytes",
                "Content-Security-Policy": Self.policy,
            ]
            if part != nil { headers["Content-Range"] = "bytes \(bytes.lowerBound)-\(bytes.upperBound - 1)/\(size)" }
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            try handle.seek(toOffset: UInt64(bytes.lowerBound))

            task.didReceive(
                HTTPURLResponse(url: url, statusCode: part == nil ? 200 : 206, httpVersion: nil, headerFields: headers)!)
            var left = bytes.count
            while left > 0 {
                let data = try await Self.read(handle, upTo: min(left, 1 << 20))
                if Task.isCancelled { return }
                if data.isEmpty { throw URLError(.cannotDecodeRawData) }
                task.didReceive(data)
                left -= data.count
            }
            task.didFinish()
        } catch {
            if Task.isCancelled { return }
            failed(path)
            task.didFailWithError(error)
        }
    }

    private static func size(of file: URL) throws -> Int {
        let values = try file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, let size = values.fileSize else { throw URLError(.fileDoesNotExist) }
        return size
    }

    /// The bytes a `Range` header asks for: `bytes=0-99`, `bytes=100-`, or `bytes=-100` for the last 100.
    private static func part(_ header: String, of size: Int) -> Range<Int>? {
        guard let match = header.wholeMatch(of: /bytes=(\d*)-(\d*)/) else { return nil }
        let (from, to) = (Int(match.1), Int(match.2))
        let start = from ?? to.map { max(0, size - $0) }
        let end = from == nil ? size : min(size, to.map { $0 + 1 } ?? size)
        guard let start, start < end else { return nil }
        return start..<end
    }

    private static func type(of file: URL) -> String {
        if file.pathExtension.lowercased() == "wasm" { return "application/wasm" }
        let type = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        return type.hasPrefix("text/") ? "\(type); charset=utf-8" : type
    }

    @concurrent
    private nonisolated static func read(_ handle: FileHandle, upTo count: Int) async throws -> Data {
        try handle.read(upToCount: count) ?? Data()
    }
}
