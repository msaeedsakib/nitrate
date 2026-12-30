import Foundation

/// The user's list of styles, in `styles.json` in the app's data. Their pictures are in `pictures/` next to it.
@MainActor @Observable
final class Styles {
    /// Newest first, then those the app came with.
    private(set) var list: [Style] = Styles.first

    @ObservationIgnored private let library: Library
    @ObservationIgnored private let channels: Channels
    @ObservationIgnored private let file: URL
    @ObservationIgnored private let pictures: URL

    enum Problem: LocalizedError {
        case noName, noLine, taken, notAPicture

        var errorDescription: String? {
            switch self {
            case .noName: "Enter a name for this style."
            case .noLine: "Describe what this style looks like."
            case .taken: "A style with this name already exists. Choose another name."
            case .notAPicture: "Nitrate can’t read this file as a picture. Choose another file."
            }
        }
    }

    private struct Stored: Codable {
        var styles: [Style]
    }

    init(places: Places, library: Library, channels: Channels) {
        self.library = library
        self.channels = channels
        file = places.support.appending(path: "styles.json")
        pictures = places.support.appending(path: "pictures", directoryHint: .isDirectory)
        if let stored = try? JSONFile.read(Stored.self, from: file) {
            list = stored.styles
            return
        }
        // A list that cannot be read is kept under another name.
        try? FileManager.default.moveItem(at: file, to: places.support.appending(path: "styles \(UUID().uuidString).json"))
        try? save(list)
    }

    // MARK: The list

    /// Copies the picture into the app's data.
    @discardableResult
    func add(name: String, line: String, picture: URL? = nil) throws -> Style {
        let style = try checked(Style(name: name, line: line), picture: picture)
        try save([style] + list)
        return style
    }

    /// The picture is the style's own, which then stays, another one, or none.
    func change(_ id: UUID, name: String, line: String, picture: URL?) throws {
        guard let index = list.firstIndex(where: { $0.id == id }) else { return }
        var list = list
        list[index].name = name
        list[index].line = line
        list[index] = try checked(list[index], picture: picture)
        try save(list)
    }

    /// Videos and identities that have the style keep it as it is now.
    func remove(_ id: UUID) throws {
        guard let style = list.first(where: { $0.id == id }) else { return }
        for video in library.videos where video.style?.isListed(id) == true {
            try library.update(video.id) { $0.style = .listed(id, last: style) }
        }
        for channel in channels.list {
            guard let styles = channel.identity?.styles, styles.contains(where: { $0.isListed(id) }) else { continue }
            let kept = styles.map { $0.isListed(id) ? .listed(id, last: style) : $0 }
            try channels.update(channel.id) { $0.identity?.styles = kept }
        }
        try save(list.filter { $0.id != id })
    }

    private func checked(_ style: Style, picture: URL?) throws -> Style {
        var style = style
        style.name = style.name.trimmingCharacters(in: .whitespacesAndNewlines)
        style.line = style.line.trimmingCharacters(in: .whitespacesAndNewlines)
        if style.name.isEmpty { throw Problem.noName }
        if let same = named(style.name), same.id != style.id { throw Problem.taken }
        if style.line.isEmpty { throw Problem.noLine }
        if picture != self.picture(style) { style.picture = try picture.map(copy) }
        return style
    }

    /// Every copy gets its own name, and none is ever deleted: a removed style that a video keeps may still show it.
    private func copy(_ picture: URL) throws -> String {
        let data = try Data(contentsOf: picture)
        guard SmallPicture.read(picture) != nil else { throw Problem.notAPicture }
        let copy = pictures.appending(path: UUID().uuidString).appendingPathExtension(picture.pathExtension)
        try FileManager.default.createDirectory(at: pictures, withIntermediateDirectories: true)
        try data.write(to: copy, options: .atomic)
        return copy.lastPathComponent
    }

    private func save(_ styles: [Style]) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONFile.write(Stored(styles: styles), to: file)
        list = styles
    }

    private func named(_ name: String) -> Style? {
        list.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    // MARK: The style of a video or an identity

    /// The style as it is in the list, or as it last was when it is no longer there. Typed text is a name without a line.
    func resolve(_ choice: StyleChoice) -> Style {
        switch choice {
        case .listed(let id, let last): list.first { $0.id == id } ?? last
        case .typed(let text): Style(name: text, line: "")
        }
    }

    func picture(_ style: Style) -> URL? {
        style.picture.map { pictures.appending(path: $0) }
    }

    /// The style in the list with this name, in any capitals, or else the text itself.
    func choice(for text: String) -> StyleChoice {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return named(text).map { .listed($0.id, last: $0) } ?? .typed(text)
    }

    /// The styles with the one this text names or describes, unless it is empty or among them.
    func adding(_ text: String, to styles: [StyleChoice]) -> [StyleChoice] {
        let choice = choice(for: text)
        let name = resolve(choice).name
        let isThere = styles.contains { resolve($0).name.caseInsensitiveCompare(name) == .orderedSame }
        return name.isEmpty || isThere ? styles : styles + [choice]
    }

    private static let first = [
        Style(name: "Story", line: "A voice tells the story as each word appears on screen."),
        Style(name: "10 from 1", line: "One clip becomes ten different reels."),
        Style(name: "Captions cut", line: "Your clip gets a headline and subtitles that appear word by word."),
        Style(name: "Cartoon", line: "Your product gets a face and starts talking."),
        Style(name: "Magazine", line: "A true story unfolds, one exquisite detail per page."),
        Style(name: "Scrapbook", line: "Your video plays on paper under hand-drawn doodles."),
        Style(name: "Live edit", line: "Cursors cut and rearrange your video to the beat."),
        Style(name: "Pop-up paper", line: "The camera flies through layers of a paper collage."),
        Style(name: "Museum", line: "Walk past a row of paintings, then step inside them."),
        Style(name: "Product stage", line: "A single product turns on a podium under a spotlight."),
        Style(name: "Words behind", line: "Giant letters stand behind you."),
        Style(name: "Interface", line: "An interface springs to life to show you a tip."),
        Style(name: "Poster", line: "A new Swiss poster fills the screen every two seconds."),
        Style(name: "Paper", line: "One key word, one cut-out object and one shade of green."),
        Style(name: "Game edit", line: "Trailer shots cut to the beat with titles layered on top."),
        Style(name: "Lyric edit", line: "Movie clips cut to the rhythm of a song you love."),
    ]
}
