import Foundation

/// An agent's change put together with what the user did meanwhile.
struct Merged: Equatable, Sendable {
    /// What is new has no `id` yet.
    var contents: Contents
    /// What was dropped, or kept against the agent's change, in words for the agent.
    var told: [String]
}

extension HandOver {
    /// Takes from the `agent` only what it changed since the `start`, and leaves everything else as the `user` has it now.
    /// `given`, `controls` and `lengths` are what the check found out about the agent's contents.
    nonisolated static func merge(
        start: Contents, agent: Contents, given: Given, user: Contents, controls: [String: [Control]],
        lengths: [String: Double]
    ) -> Merged {
        var merge = Merge(start, agent, given, user, controls, lengths)
        return merge.run()
    }
}

/// While parts are merged, `scene` holds the `id` of a scene and not its name.
private struct Merge {
    private let start: Contents
    private let agent: Contents
    private let user: Contents
    /// The scenes that stand in the agent's own list, in its order.
    private let agentOrder: [String]
    private let controls: [String: [Control]]
    private let lengths: [String: Double]

    private var scenes: [SceneItem] = []
    private var told: [String] = []

    init(
        _ start: Contents, _ agent: Contents, _ given: Given, _ user: Contents, _ controls: [String: [Control]],
        _ lengths: [String: Double]
    ) {
        self.start = start.withSceneIDs()
        self.user = user.withSceneIDs()
        var agent = agent
        agentOrder = agent.complete(from: self.start, given)
        self.agent = agent
        self.controls = controls
        self.lengths = lengths
    }

    mutating func run() -> Merged {
        var merged = user
        let conflicts = Contents.fields.compactMap { $0.merge(start, agent, &merged) }
        tell("video.json", conflicts)
        merged.controls = videoControls()
        merged.captionsValues = values(
            Stage.captionsPage, start.captionsValues, agent.captionsValues, user.captionsValues,
            for: merged.captionsPage == nil ? [] : controls[""])
        scenes = ordered(mergedScenes())
        merged.scenes = scenes
        merged.sounds = parts(\.sounds)
        merged.captions = parts(\.captions)
        merged.top = parts(\.top)
        tellOfRemovedScenes(merged)

        merged.numberClips()
        merged = merged.withSceneNames()
        let known = Set((start.scenes + user.scenes).map(\.id))
        for index in merged.scenes.indices where !known.contains(merged.scenes[index].id) { merged.scenes[index].id = "" }
        return Merged(contents: merged, told: told)
    }

    // MARK: Fields and values

    private mutating func tell(_ place: String, _ conflicts: [String]) {
        if conflicts.isEmpty { return }
        let fields = conflicts.map { "`\($0)`" }.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))
        told.append("\(place): The user changed \(fields) too, and the user's change stays.")
    }

    /// Which controls there are comes from the agent.
    private mutating func videoControls() -> [Control] {
        func values(_ contents: Contents) -> [String: ControlValue] {
            Dictionary(contents.controls.map { ($0.name, $0.value) }) { first, _ in first }
        }
        let values = self.values("video.json", values(start), values(agent), values(user), for: agent.controls)
        return agent.controls.map { control in
            var control = control
            control.value = values[control.name] ?? control.value
            return control
        }
    }

    /// The values of a page. One its controls do not take falls back to what the agent handed over.
    private mutating func values(
        _ place: String, _ old: [String: ControlValue], _ agents: [String: ControlValue], _ users: [String: ControlValue],
        for controls: [Control]?
    ) -> [String: ControlValue] {
        var merged: [String: ControlValue] = [:]
        for name in Set(agents.keys).union(users.keys).sorted() {
            let (old, agents, users) = (old[name], agents[name], users[name])
            let isConflict = agents != old && users != old && agents != users
            let value = agents == old || isConflict ? users : agents
            let control = controls?.first { $0.name == name }
            if let value, controls != nil, control?.takes(value) != true {
                let reason = control == nil ? "the control is gone" : "the control does not take it"
                told.append("\(place): The value of the control \"\(name)\" was dropped, since \(reason).")
                merged[name] = agents.flatMap { control?.takes($0) == true ? $0 : nil }
            } else {
                merged[name] = value
                if isConflict {
                    told.append("\(place): The user changed the value of the control \"\(name)\" too, and the user's stays.")
                }
            }
        }
        return merged
    }

    // MARK: Parts

    /// The parts the user has and the agent did not remove, with the agent's changes. Those that only the user has stay as
    /// they are.
    private func drafts<Item: Mergeable>(_ list: KeyPath<Contents, [Item]>) -> [Draft<Item>] {
        user[keyPath: list].compactMap { own in
            guard let old = start[keyPath: list][own.id] else { return Draft(part: own, own: own) }
            guard let agents = agent[keyPath: list][own.id] else { return nil }
            var part = own
            let conflicts = Item.fields.compactMap { $0.merge(old, agents, &part) }
            return Draft(part: part, own: own, old: old, agents: agents, conflicts: conflicts)
        }
    }

    private func newOfAgent<Item: Part>(_ list: KeyPath<Contents, [Item]>) -> [Item] {
        agent[keyPath: list].filter { start[keyPath: list][$0.id] == nil }
    }

    private mutating func mergedScenes() -> [SceneItem] {
        drafts(\.scenes).map { draft in
            guard let old = draft.old, let agents = draft.agents else { return draft.part }
            var draft = draft
            let place = draft.part.place
            draft.part.values = values(
                place, old.values, agents.values, draft.own.values, for: agents.clip == nil ? controls[agents.name] : nil)
            if draft.dropCuts(leaving: 0.5 - Frames.tolerance, of: draft.part.length) {
                told.append("\(place): The user's cuts were dropped, since less than 0.5 seconds would be left.")
            }
            tell(place, draft.conflicts)
            return draft.part
        } + newOfAgent(\.scenes)
    }

    /// The scenes in the agent's order, or in the user's when the user changed it. What only the other order has goes after
    /// the one it follows there.
    private mutating func ordered(_ scenes: [SceneItem]) -> [SceneItem] {
        let userOrder = user.scenes.map(\.id)
        let shared = scenes.map(\.id).filter { start.scenes[$0] != nil && agentOrder.contains($0) }
        let (old, agents, users) = (
            start.scenes.map(\.id).filter(shared.contains), agentOrder.filter(shared.contains),
            userOrder.filter(shared.contains)
        )
        if users != old, agents != old, agents != users {
            told.append("scenes: The user changed the order too, and the user's order stays.")
        }
        let (first, second) = users == old ? (agentOrder, userOrder) : (userOrder, agentOrder)
        var order = first.filter { scenes[$0] != nil }
        for (index, id) in second.enumerated() where scenes[id] != nil && !order.contains(id) {
            let before = second[..<index].last(where: order.contains).flatMap(order.firstIndex)
            order.insert(id, at: before.map { $0 + 1 } ?? 0)
        }
        return order.compactMap { scenes[$0] }
    }

    private mutating func parts<Item: Belonging>(_ list: KeyPath<Contents, [Item]>) -> [Item] {
        var merged: [Item] = drafts(list).compactMap { draft in
            guard has(draft.part.scene) else { return nil }
            var draft = draft
            let place = draft.part.place
            if startsAfterItsScene(draft) {
                told.append("\(place): It was dropped, since it would start after the new end of its scene.")
                return nil
            }
            if let problem = Item.fit(&draft, lengths) { told.append("\(place): \(problem)") }
            tell(place, draft.conflicts)
            return draft.part
        }
        for var part in newOfAgent(list) where has(part.scene) {
            part.id = ""
            merged.append(part)
        }
        for old in start[keyPath: list] {
            let (agents, users) = (agent[keyPath: list][old.id], user[keyPath: list][old.id])
            if agents == nil, let users, users != old, has(users.scene) {
                told.append("\(users.place): You removed it, so it is gone, although the user had changed it.")
            } else if users == nil, let agents, agents != old, has(agents.scene) {
                told.append("\(agents.place): The user removed it, so it stays away, and your change to it was not taken over.")
            }
        }
        return merged
    }

    /// Without a scene it belongs to the whole video.
    private func has(_ scene: String?) -> Bool {
        scene.map { scenes[$0] != nil } ?? true
    }

    /// Only in a scene that is shorter now, and not when the agent itself put it there.
    private func startsAfterItsScene<Item: Belonging>(_ draft: Draft<Item>) -> Bool {
        guard let id = draft.part.scene, let scene = scenes[id], let old = start.scenes[id], scene.length < old.length,
            draft.part.start > scene.length + Frames.tolerance
        else { return false }
        func isThere(_ part: Item?) -> Bool { part?.scene == id && part?.start == draft.part.start }
        return !isThere(draft.agents) || isThere(draft.old)
    }

    /// A scene that one removed and the other one changed, or gave something that went with it.
    private mutating func tellOfRemovedScenes(_ merged: Contents) {
        for old in start.scenes where scenes[old.id] == nil {
            func isChanged(in other: Contents) -> Bool {
                func hasNew<Item: Belonging>(_ list: KeyPath<Contents, [Item]>) -> Bool {
                    other[keyPath: list].contains {
                        $0.scene == old.id && $0 != start[keyPath: list][$0.id] && merged[keyPath: list][$0.id] == nil
                    }
                }
                return other.scenes[old.id] != old || hasNew(\.sounds) || hasNew(\.captions) || hasNew(\.top)
            }
            if user.scenes[old.id] != nil, isChanged(in: user) {
                told.append(
                    "\(old.place): You removed it, so it is gone with everything that belongs to it, although the user had "
                        + "changed it or added something to it.")
            } else if agent.scenes[old.id] != nil, isChanged(in: agent) {
                told.append(
                    "\(old.place): The user removed it, so it stays away with everything that belongs to it, and your changes "
                        + "to it were not taken over.")
            }
        }
    }
}

// MARK: What can be merged

/// A field that is merged by itself.
private struct Field<Owner> {
    /// Changes the user's owner of the field. Gives the field's name when both changed it to different values.
    let merge: (_ old: Owner, _ agents: Owner, _ users: inout Owner) -> String?

    init<Value: Equatable>(_ name: String, _ path: WritableKeyPath<Owner, Value>) {
        merge = { old, agents, users in
            if agents[keyPath: path] == old[keyPath: path] || agents[keyPath: path] == users[keyPath: path] { return nil }
            guard users[keyPath: path] == old[keyPath: path] else { return name }
            users[keyPath: path] = agents[keyPath: path]
            return nil
        }
    }
}

private protocol Mergeable: Part {
    static var fields: [Field<Self>] { get }
}

/// A part on its way into the merged contents. Without `old` and `agents` only the user has it.
private struct Draft<Item: Part> {
    var part: Item
    let own: Item
    var old: Item?
    var agents: Item?
    /// The fields in which the user's change stood against the agent's.
    var conflicts: [String] = []
}

/// Something that belongs to a scene or to the whole video.
private protocol Belonging: Mergeable {
    var scene: String? { get set }
    var start: Double { get }
    var place: String { get }

    /// Puts right what does not go together any more. Gives what was dropped.
    static func fit(_ draft: inout Draft<Self>, _ lengths: [String: Double]) -> String?
}

private protocol Cuttable {
    var cutStart: Double { get set }
    var cutEnd: Double { get set }
}

extension Cuttable {
    fileprivate func isCut(leaving least: Double, of length: Double) -> Bool {
        cutStart + cutEnd == 0 || length - cutStart - cutEnd > least
    }
}

extension Draft where Item: Cuttable {
    /// Cuts that leave too little fall back to what the agent handed over, or to none.
    fileprivate mutating func dropCuts(leaving least: Double, of length: Double) -> Bool {
        if part.isCut(leaving: least, of: length) { return false }
        let agents = agents.flatMap { $0.isCut(leaving: least, of: length) ? $0 : nil }
        part.cutStart = agents?.cutStart ?? 0
        part.cutEnd = agents?.cutEnd ?? 0
        conflicts.removeAll { ["cutStart", "cutEnd"].contains($0) }
        return true
    }
}

extension Contents {
    fileprivate static var fields: [Field<Contents>] {
        [
            Field("width", \.width), Field("height", \.height), Field("fps", \.fps),
            Field("captionsPage", \.captionsPage),
        ]
    }
}

extension SceneItem: Mergeable, Cuttable {
    /// `values` are merged one by one.
    fileprivate static var fields: [Field<SceneItem>] {
        [
            Field("name", \.name), Field("page", \.page), Field("clip", \.clip), Field("volume", \.volume),
            Field("length", \.length), Field("overlap", \.overlap), Field("cutStart", \.cutStart),
            Field("cutEnd", \.cutEnd),
        ]
    }

    var place: String { "scene \"\(name)\"" }
}

extension Sound: Belonging, Cuttable {
    fileprivate static var fields: [Field<Sound>] {
        [
            Field("name", \.name), Field("file", \.file), Field("scene", \.scene), Field("at", \.at),
            Field("volume", \.volume), Field("cutStart", \.cutStart), Field("cutEnd", \.cutEnd),
        ]
    }

    fileprivate var start: Double { at }
    var place: String { "sound \"\(name)\"" }

    fileprivate static func fit(_ draft: inout Draft<Sound>, _ lengths: [String: Double]) -> String? {
        guard let length = lengths[draft.part.file], draft.dropCuts(leaving: Frames.tolerance, of: length) else { return nil }
        return "The user's cuts were dropped, since nothing would be left of the sound."
    }
}

extension Caption: Belonging, Spanned {
    fileprivate static var fields: [Field<Caption>] {
        [Field("text", \.text), Field("scene", \.scene), Field("from", \.from), Field("to", \.to)]
    }

    var place: String { "caption \"\(text)\"" }
}

extension Top: Belonging, Spanned {
    fileprivate static var fields: [Field<Top>] {
        [
            Field("type", \.type), Field("file", \.file), Field("text", \.text), Field("font", \.font),
            Field("size", \.size), Field("color", \.color), Field("x", \.x), Field("y", \.y), Field("width", \.width),
            Field("scene", \.scene), Field("from", \.from), Field("to", \.to), Field("cutStart", \.cutStart),
            Field("volume", \.volume),
        ]
    }

    var place: String { "\(type.rawValue) on top \"\(text ?? file ?? "")\"" }
}

private protocol Spanned {
    var from: Double { get set }
    var to: Double { get set }
}

extension Belonging where Self: Spanned {
    fileprivate var start: Double { from }

    /// When one end comes from each side, the end can lie before the beginning. Then both are the user's.
    fileprivate static func fit(_ draft: inout Draft<Self>, _ lengths: [String: Double]) -> String? {
        if draft.part.to > draft.part.from { return nil }
        (draft.part.from, draft.part.to) = (draft.own.from, draft.own.to)
        draft.conflicts = draft.conflicts.filter { !["from", "to"].contains($0) } + ["from", "to"]
        return nil
    }
}

extension Array where Element: Part {
    fileprivate subscript(id: String) -> Element? { first { $0.id == id } }

    /// Gives each part the `id` of the one it was at the start. Without one from there it is looked for by the likenesses,
    /// one after the other. What matches nothing gets an `id` only for the merge.
    fileprivate mutating func match(_ old: [Element], by likenesses: ((Element, Element) -> Bool)...) {
        let known = Set(old.map(\.id))
        var left = old
        var matched: Set<Int> = []
        func take(_ isSame: (Element, Element) -> Bool) {
            for index in indices where !matched.contains(index) {
                guard let place = left.firstIndex(where: { isSame(self[index], $0) }) else { continue }
                self[index].id = left.remove(at: place).id
                matched.insert(index)
            }
        }
        // An agent may have copied a part together with its `id`.
        take { $0.id == $1.id && likenesses[0]($0, $1) }
        take { $0.id == $1.id }
        for isLike in likenesses { take { !known.contains($0.id) && isLike($0, $1) } }
        for index in indices where !matched.contains(index) { self[index].id = UUID().uuidString }
    }
}

extension Array where Element: Part & Cuttable {
    fileprivate mutating func keepCuts(of old: [Element], unless given: [Set<String>]) {
        for (index, given) in zip(indices, given) {
            guard let old = old[self[index].id] else { continue }
            if !given.contains("cutStart") { self[index].cutStart = old.cutStart }
            if !given.contains("cutEnd") { self[index].cutEnd = old.cutEnd }
        }
    }
}

extension Contents {
    /// Matches everything with the start and fills in what counts as unchanged when the agent leaves it out. Gives the order
    /// of the scenes that the agent listed.
    fileprivate mutating func complete(from start: Contents, _ given: Given) -> [String] {
        let listsScenes = scenes.contains { start.scenes[$0.id] != nil }
        let listsTop = given.top && (top.isEmpty || top.contains { start.top[$0.id] != nil })

        scenes.match(start.scenes, by: { $0.name == $1.name })
        self = withSceneIDs()
        sounds.match(start.sounds, by: { $0.name == $1.name && $0.scene == $1.scene }, { $0.name == $1.name })
        captions.match(start.captions, by: { $0.text == $1.text && $0.scene == $1.scene })
        top.match(start.top, by: { ($0.type, $0.file, $0.text) == ($1.type, $1.file, $1.text) })

        scenes.keepCuts(of: start.scenes, unless: given.scenes)
        sounds.keepCuts(of: start.sounds, unless: given.sounds)
        for (index, given) in zip(scenes.indices, given.scenes) where !given.contains("values") {
            scenes[index].values = start.scenes[scenes[index].id]?.values ?? [:]
        }
        for (index, given) in zip(top.indices, given.things) where !given.contains("cutStart") {
            top[index].cutStart = start.top[top[index].id]?.cutStart ?? 0
        }
        if !given.captionsValues { captionsValues = start.captionsValues }
        if !listsTop { top += start.top.filter { top[$0.id] == nil } }

        let order = scenes.map(\.id)
        if !listsScenes {
            // What belongs to an own clip cannot stand in a file that does not have the clip.
            let clips = start.scenes.filter { $0.clip != nil && scenes[$0.id] == nil }
            scenes += clips
            sounds += start.sounds.filter { $0.scene.flatMap { clips[$0] } != nil && sounds[$0.id] == nil }
            captions += start.captions.filter { $0.scene.flatMap { clips[$0] } != nil && captions[$0.id] == nil }
        }
        return order
    }

    /// With the `id`s of scenes in place of their names, so that what belongs to a scene still does under another name.
    fileprivate func withSceneIDs() -> Contents {
        withScenes(Dictionary(scenes.map { ($0.name, $0.id) }) { first, _ in first })
    }

    fileprivate func withSceneNames() -> Contents {
        withScenes(Dictionary(scenes.map { ($0.id, $0.name) }) { first, _ in first })
    }

    private func withScenes(_ names: [String: String]) -> Contents {
        func rename(_ parts: inout [some Belonging]) {
            for index in parts.indices { parts[index].scene = parts[index].scene.map { names[$0] ?? $0 } }
        }
        var contents = self
        rename(&contents.sounds)
        rename(&contents.captions)
        rename(&contents.top)
        return contents
    }

    /// An own clip whose name the agent gave to another scene meanwhile gets a number.
    fileprivate mutating func numberClips() {
        for index in scenes.indices where scenes[index].clip != nil {
            let taken = Set(scenes.indices.filter { $0 != index }.map { scenes[$0].name })
            let name = scenes[index].name
            var number = 2
            while taken.contains(scenes[index].name) {
                scenes[index].name = "\(name) \(number)"
                number += 1
            }
        }
    }
}
