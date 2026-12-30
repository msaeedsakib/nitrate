import Foundation
import LocalHTTP

extension StandIn {
    /// A release on GitHub, whose file is called after its tag.
    public struct Release: Sendable {
        public var tag: String
        public var notes: String
        /// Nothing when the release has no file.
        public var zip: Data?

        public init(tag: String, notes: String = "", zip: Data? = nil) {
            self.tag = tag
            self.notes = notes
            self.zip = zip
        }
    }

    func github(_ request: Request, _ behavior: Behavior) -> Response {
        func refusal(_ status: Int, _ message: String) -> Response {
            .json(status, ["message": message, "status": "\(status)"])
        }
        if let (status, reason) = behavior.failure { return refusal(status, reason) }
        guard request.method == "GET", let release = behavior.release else { return refusal(404, "Not Found") }
        let name = "Nitrate-\(release.tag.trimmingPrefix("v")).zip"
        let download = "/msaeedsakib/nitrate/releases/download/\(release.tag)/\(name)"
        switch request.path {
        case "/repos/msaeedsakib/nitrate/releases/latest":
            let assets = release.zip.map { zip -> [[String: Any]] in
                let address = "http://\(request.headers["host"] ?? "")\(download)"
                return [["name": name, "size": zip.count, "browser_download_url": address]]
            }
            return .json(200, ["tag_name": release.tag, "body": release.notes, "assets": assets ?? []])
        case download:
            guard let zip = release.zip else { return refusal(404, "Not Found") }
            return Response(status: 200, headers: ["Content-Type": "application/zip"], body: .parts(AsyncThrowingStream { parts in
                Task {
                    let size = max(1, zip.count / 100)
                    for start in stride(from: 0, to: zip.count, by: size) {
                        parts.yield(zip[start..<min(start + size, zip.count)])
                        try? await Task.sleep(for: behavior.zipTakes / 100)
                    }
                    parts.finish()
                }
            }))
        default: return refusal(404, "Not Found")
        }
    }
}
