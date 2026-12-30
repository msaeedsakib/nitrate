import AppKit

/// Shows moments of a video side by side in one picture, each marked with its time.
@MainActor
enum Look {
    static let limits = 1...16
    /// After a page went wrong, no more moments are drawn once this is over. One that hangs takes its time every time, and an
    /// agent does not wait for ever.
    private static let patience = Duration.seconds(10)

    /// With the name of a scene, that one is shown alone: uncut, over black and without what lies over it, and the moments
    /// count from its start. Also gives what went wrong in the pages. A moment that could not be drawn says so in its place.
    static func sheet(
        folder: URL, contents: Contents, scene: String?, moments: [Double]
    ) async throws -> (CGImage, [String]) {
        guard limits.contains(moments.count) else {
            throw ToolProblem(
                message: "`moments` takes \(limits.lowerBound) to \(limits.upperBound) moments, and there are \(moments.count).")
        }
        let contents = try scene.map(contents.alone) ?? contents
        let shown = scene.map { "the scene \"\($0)\"" } ?? "the video"
        let times = try moments.map { try frame(at: $0, of: contents, called: shown) }

        let grid = LookGrid(count: moments.count, width: contents.width, height: contents.height)
        let sheet = CGContext(
            data: nil, width: Int(grid.size.width), height: Int(grid.size.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        sheet.interpolationQuality = .high
        sheet.setFillColor(CGColor(srgbRed: 0.2, green: 0.2, blue: 0.2, alpha: 1))
        sheet.fill(CGRect(origin: .zero, size: grid.size))

        let stage = Stage(contents: contents, folder: folder)
        defer { stage.close() }
        var failures: [(moment: Double, failure: SceneFailure)] = []
        var skipped: [Double] = []
        let begin = ContinuousClock.now
        for (index, moment) in moments.enumerated() {
            let place = grid.place(index)
            write("\(moment.seconds) s", at: CGPoint(x: place.minX, y: place.maxY + 11), into: sheet)
            do {
                if !failures.isEmpty, begin.duration(to: .now) > patience {
                    skipped.append(moment)
                } else {
                    sheet.draw(try await stage.picture(at: times[index]), in: place)
                    continue
                }
            } catch let failure as SceneFailure {
                failures.append((moment, failure))
            }
            write("no picture", at: CGPoint(x: place.minX + 12, y: place.midY), into: sheet)
        }
        stage.close()

        var errors = failures.map { moment, failure in
            let own = scene == nil && contents.scenes.contains { $0.name == failure.scene }
            let time = own ? ", \(failure.moment.seconds) s from its uncut start" : ""
            return "At \(moment.seconds) s, in \(called(failure.scene))\(time): \(failure.message)"
        }
        if !skipped.isEmpty {
            let list = skipped.map { "\($0.seconds) s" }.joined(separator: ", ")
            errors.append("Not drawn, since the pages before took too long: \(list).")
        }
        for note in stage.notes where !failures.contains(where: { $0.failure.message == note.message }) {
            errors.append("In \(called(note.scene)): \(note.message)")
        }
        return (sheet.makeImage()!, errors)
    }

    /// The time of the frame that a video file shows at a moment.
    private static func frame(at moment: Double, of contents: Contents, called name: String) throws -> Double {
        let length = Times(contents).length
        let fps = Double(contents.fps)
        let last = Double(Frames.count(length, fps: contents.fps) - 1)
        guard moment >= 0 else { throw ToolProblem(message: "A moment cannot be before 0, and \(moment.seconds) is.") }
        guard moment < length - Frames.tolerance else {
            throw ToolProblem(
                message: "\(moment.seconds) s is past the end: \(name) lasts \(length.seconds) s, and its last frame is at "
                    + "\((max(0, last) / fps).seconds) s.")
        }
        return min(((moment + Frames.tolerance) * fps).rounded(.down), last) / fps
    }

    private static func called(_ scene: String) -> String {
        [Stage.captionsPage, Stage.ownPage].contains(scene) ? "the \(scene)" : "the scene \"\(scene)\""
    }

    private static func write(_ text: String, at point: CGPoint, into sheet: CGContext) {
        let line = CTLineCreateWithAttributedString(
            NSAttributedString(
                string: text,
                attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 26, weight: .semibold),
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor.white,
                ]))
        sheet.textPosition = point
        CTLineDraw(line, sheet)
    }
}

/// Where the pictures of a sheet stand: in rows, as large as they can be. Counted from the lower left corner.
struct LookGrid {
    private static let longest = 1600.0
    private static let gap = 8.0
    /// The height of the strip with the time above each picture.
    private static let strip = 40.0

    let size: CGSize
    private let columns: Int
    private let picture: CGSize

    init(count: Int, width: Int, height: Int) {
        let (width, height) = (Double(width), Double(height))
        func scale(_ columns: Int) -> Double {
            let rows = Double((count + columns - 1) / columns)
            let columns = Double(columns)
            return min(
                (Self.longest - Self.gap * (columns + 1)) / (columns * width),
                (Self.longest - (Self.gap + Self.strip) * rows - Self.gap) / (rows * height))
        }
        columns = (1...count).max { scale($0) < scale($1) }!
        picture = CGSize(
            width: (width * scale(columns)).rounded(.down), height: (height * scale(columns)).rounded(.down))
        size = CGSize(
            width: Double(columns) * (picture.width + Self.gap) + Self.gap,
            height: Double((count + columns - 1) / columns) * (picture.height + Self.strip + Self.gap) + Self.gap)
    }

    func place(_ index: Int) -> CGRect {
        let (row, column) = index.quotientAndRemainder(dividingBy: columns)
        return CGRect(
            origin: CGPoint(
                x: Self.gap + Double(column) * (picture.width + Self.gap),
                y: size.height - Double(row + 1) * (picture.height + Self.strip + Self.gap)),
            size: picture)
    }
}

extension Contents {
    /// Only one scene, uncut and with nothing over it.
    fileprivate func alone(_ name: String) throws -> Contents {
        guard var scene = scenes.first(where: { $0.name == name }) else {
            throw ToolProblem.noScene(name, among: scenes.map(\.name))
        }
        (scene.overlap, scene.cutStart, scene.cutEnd) = (0, 0, 0)
        return Contents(width: width, height: height, fps: fps, controls: controls, scenes: [scene])
    }
}

extension ToolProblem {
    static func noScene(_ name: String, among names: [String]) -> ToolProblem {
        let list = names.map { "\"\($0)\"" }.joined(separator: ", ")
        return ToolProblem(message: "There is no scene \"\(name)\" in video.json. The scenes there are: \(list).")
    }
}

extension Double {
    /// A time in words for the agent.
    var seconds: String {
        formatted(.number.precision(.fractionLength(0...3)).grouping(.never).locale(Locale(identifier: "en_US_POSIX")))
    }
}
