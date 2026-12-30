import Foundation

/// Something that is wrong in a `video.json`, in words for the agent.
struct ContentsProblem: Error, Hashable {
    /// The part it is in, such as `scene 3 "Net"`, or `video.json` for the fields of the video itself.
    let place: String
    let message: String

    var words: String { "\(place): \(message)" }
}

extension Contents {
    /// Everything that is wrong with a `video.json`. When there is nothing, it can be read. Whether files exist and pages
    /// work is not looked at.
    static func problems(in data: Data, shape: Shape) -> [ContentsProblem] {
        let report = Report()
        do {
            let json = try JSONDecoder().decode(JSON.self, from: data)
            let video = Fields(json: json, place: "video.json", report: report)
            if case .object = json { video.checkVideo(shape: shape) } else { video.say("It has to be an object.") }
        } catch {
            var reason = ""
            if case DecodingError.dataCorrupted(let context) = error, let cause = context.underlyingError as? NSError {
                reason = cause.userInfo[NSDebugDescriptionErrorKey] as? String ?? ""
            }
            report.problems = [ContentsProblem(place: "video.json", message: "It is not valid JSON. \(reason)")]
        }
        return report.problems
    }
}

extension Control {
    /// The `controls` of a page that are right, and what is wrong with the others.
    static func read(_ data: Data) -> (controls: [Control], problems: [ContentsProblem]) {
        let report = Report()
        let list = (try? JSONDecoder().decode(JSON.self, from: data)) ?? .null
        Fields(json: .object(["controls": list]), place: "scene", report: report).checkControls()
        let read = (try? JSONDecoder().decode([Read].self, from: data)) ?? []
        return (read.compactMap(\.control), report.problems)
    }

    private struct Read: Decodable {
        let control: Control?

        init(from decoder: any Decoder) {
            let control = try? Control(from: decoder)
            self.control = control.flatMap { $0.takes($0.value) ? $0 : nil }
        }
    }
}

private final class Report {
    var problems: [ContentsProblem] = []
}

/// The numbers a field takes.
private struct Allowed {
    let words: String
    let takes: (Double) -> Bool

    static var any: Allowed { Allowed(words: "a number") { _ in true } }
    static var zeroOrMore: Allowed { Allowed(words: "0 or more") { $0 >= 0 } }
    static var aboveZero: Allowed { Allowed(words: "more than 0") { $0 > 0 } }
    static var volume: Allowed { Allowed(words: "from 0 to 2") { 0...2 ~= $0 } }
}

/// An object in the file. Reports what is wrong with its fields.
private struct Fields {
    let json: JSON
    let place: String
    let report: Report

    func say(_ message: String) {
        report.problems.append(ContentsProblem(place: place, message: message))
    }

    // MARK: The video and its parts

    func checkVideo(shape: Shape) {
        let (width, height) = (number("width", needed: true), number("height", needed: true))
        if let width, let height, (width, height) != (Double(shape.width), Double(shape.height)) {
            say("`width` and `height` have to be \(shape.width) and \(shape.height), since the video is \(shape.rawValue).")
        }
        if let fps = number("fps", needed: true), fps != 30, fps != 60 { say("`fps` has to be 30 or 60.") }
        text("captionsPage", empty: false)
        values("captionsValues")

        checkControls()

        let scenes = parts("scenes", called: "scene", by: "name")
        if json["scenes"] == nil || json["scenes"] == .list([]) { say("`scenes` needs at least one scene.") }
        scenes.forEach { $0.checkScene() }
        sayRepeated(scenes)

        let names = Set(scenes.compactMap { $0.json["name"]?.text })
        parts("sounds", called: "sound", by: "name").forEach { $0.checkSound(scenes: names) }
        parts("captions", called: "caption", by: "text").forEach { $0.checkCaption(scenes: names) }
        parts("top", called: "thing on top", by: "text").forEach { $0.checkTop(scenes: names) }
    }

    func checkControls() {
        let controls = parts("controls", called: "control", by: "name")
        controls.forEach { $0.checkControl() }
        sayRepeated(controls)
    }

    private func checkScene() {
        text("id")
        text("name", needed: true, empty: false)
        text("page", needed: json["clip"] == nil, empty: false)
        text("clip", empty: false)
        number("volume", .volume)
        number("length", needed: true, .aboveZero)
        number("overlap", .zeroOrMore)
        number("cutStart", .zeroOrMore)
        number("cutEnd", .zeroOrMore)
        values("values")
    }

    private func checkSound(scenes: Set<String>) {
        text("id")
        text("name", needed: true, empty: false)
        if let file = text("file", needed: true, empty: false), !file.isEmpty,
            !["wav", "m4a", "mp3", "mp4", "mov"].contains((file as NSString).pathExtension.lowercased())
        {
            say("`file` has to be a WAV, M4A or MP3 file, or an MP4 or MOV clip.")
        }
        checkScene(in: scenes)
        number("at", needed: true, .zeroOrMore)
        number("volume", .volume)
        number("cutStart", .zeroOrMore)
        number("cutEnd", .zeroOrMore)
    }

    private func checkCaption(scenes: Set<String>) {
        text("id")
        text("text", needed: true)
        checkScene(in: scenes)
        checkSpan()
    }

    private func checkTop(scenes: Set<String>) {
        text("id")
        let kind = text("type", needed: true).map { Top.Kind(rawValue: $0) }
        if kind == .some(nil) { say("`type` has to be `clip`, `picture` or `text`.") }
        let words = kind == .text
        let footage = kind == .clip || kind == .picture
        text("file", needed: footage, empty: false)
        number("width", needed: footage, .aboveZero)
        text("text", needed: words)
        text("font", needed: words)
        number("size", needed: words, .aboveZero)
        if let color = text("color", needed: words), !color.isColor { say("`color` has to be a colour written as `#rrggbb`.") }
        number("x", needed: true)
        number("y", needed: true)
        checkScene(in: scenes)
        checkSpan()
        number("cutStart", .zeroOrMore)
        number("volume", .volume)
    }

    /// The value is looked at only when it is known what the control takes.
    private func checkControl() {
        text("name", needed: true, empty: false)
        text("label")
        if json["value"] == nil { say("`value` is missing.") }
        let kind = text("type", needed: true).map { Control.Kind(rawValue: $0) }
        if kind == .some(nil) { say("`type` has to be `text`, `number`, `color`, `choice` or `file`.") }
        let min = number("min", needed: kind == .number)
        let max = number("max", needed: kind == .number)
        if let min, let max, max <= min { return say("`max` has to be above `min`.") }
        let options = texts("options", needed: kind == .choice)

        guard let kind = kind ?? nil, let value = json["value"] else { return }
        if kind == .number, min == nil || max == nil { return }
        if kind == .choice, options == nil { return }
        let control = Control(name: "", label: "", type: kind, value: .text(""), min: min, max: max, options: options)
        if let value = value.controlValue, control.takes(value) { return }
        switch kind {
        case .text: say("`value` has to be text.")
        case .number: say("`value` has to be a number from `min` to `max`.")
        case .color: say("`value` has to be a colour written as `#rrggbb`.")
        case .choice: say("`value` has to be one of `options`.")
        case .file: say("`value` has to be a path that starts with `/`.")
        }
    }

    private func checkSpan() {
        let (from, to) = (number("from", needed: true), number("to", needed: true))
        if let from, let to, to <= from { say("`to` has to be later than `from`.") }
    }

    private func checkScene(in scenes: Set<String>) {
        if let scene = text("scene"), !scenes.contains(scene) { say("`scene` is \"\(scene)\", but no scene has that name.") }
    }

    private func sayRepeated(_ parts: [Fields]) {
        var names: Set<String> = []
        for part in parts {
            if let name = part.json["name"]?.text, !name.isEmpty, !names.insert(name).inserted {
                part.say("The name \"\(name)\" is used twice.")
            }
        }
    }

    // MARK: Single fields

    @discardableResult
    private func text(_ field: String, needed: Bool = false, empty: Bool = true) -> String? {
        guard let value = value(of: field, needed: needed) else { return nil }
        guard let text = value.text else {
            say("`\(field)` has to be text.")
            return nil
        }
        if text.isEmpty, !empty { say("`\(field)` is empty.") }
        return text
    }

    @discardableResult
    private func number(_ field: String, needed: Bool = false, _ allowed: Allowed = .any) -> Double? {
        guard let value = value(of: field, needed: needed) else { return nil }
        guard case .number(let number) = value else {
            say("`\(field)` has to be a number.")
            return nil
        }
        if !allowed.takes(number) { say("`\(field)` has to be \(allowed.words).") }
        return number
    }

    private func texts(_ field: String, needed: Bool) -> [String]? {
        guard let value = value(of: field, needed: needed) else { return nil }
        guard case .list(let list) = value, !list.contains(where: { $0.text == nil }) else {
            say("`\(field)` has to be a list of texts.")
            return nil
        }
        return list.compactMap(\.text)
    }

    /// Values by the names of controls.
    private func values(_ field: String) {
        guard let value = json[field] else { return }
        guard case .object(let values) = value else { return say("`\(field)` has to be an object of values by control name.") }
        for name in values.keys.sorted() where values[name]?.controlValue == nil {
            say("The value of \"\(name)\" in `\(field)` has to be text or a number.")
        }
    }

    /// The objects in a list. The place of each is its number and the words in one of its fields.
    private func parts(_ field: String, called kind: String, by name: String) -> [Fields] {
        guard let value = json[field] else { return [] }
        guard case .list(let list) = value else {
            say("`\(field)` has to be a list.")
            return []
        }
        return list.enumerated().compactMap { index, json in
            let words = json[name]?.text.map { " \"\($0)\"" } ?? ""
            let part = Fields(json: json, place: "\(kind) \(index + 1)\(words)", report: report)
            if case .object = json { return part }
            part.say("It has to be an object.")
            return nil
        }
    }

    private func value(of field: String, needed: Bool) -> JSON? {
        let value = json[field]
        if value == nil, needed { say("`\(field)` is missing.") }
        return value
    }
}
