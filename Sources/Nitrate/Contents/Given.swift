import Foundation

/// Which of the fields that hold the user's edits stood in a `video.json`. `Contents` cannot tell a field that is missing
/// from one that holds its starting value.
struct Given: Equatable, Sendable {
    var top: Bool
    var captionsValues: Bool
    /// For each scene and each sound the names among `cutStart`, `cutEnd` and `values` that it has.
    var scenes: [Set<String>]
    var sounds: [Set<String>]
    /// The same for each thing on top.
    var things: [Set<String>] = []

    static func read(_ folder: URL) throws -> Given {
        let video = try JSONDecoder().decode(JSON.self, from: Data(contentsOf: Contents.file(in: folder)))
        func names(_ list: String) -> [Set<String>] {
            guard case .list(let parts) = video[list] else { return [] }
            return parts.map { part in Set(["cutStart", "cutEnd", "values"].filter { part[$0] != nil }) }
        }
        return Given(
            top: video["top"] != nil, captionsValues: video["captionsValues"] != nil, scenes: names("scenes"),
            sounds: names("sounds"), things: names("top"))
    }
}
