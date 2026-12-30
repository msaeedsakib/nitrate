import Foundation
import Testing

@testable import Nitrate

struct MergeTests {
    private let start = Contents(
        width: 1080, height: 1920, fps: 30,
        controls: [Control(name: "accent", label: "Accent", type: .color, value: .text("#ffd166"))],
        scenes: [
            SceneItem(id: "press", name: "Press", page: "press.html", length: 4),
            SceneItem(id: "coil", name: "Coil", page: "coil.html", length: 5, overlap: 0.4),
            SceneItem(id: "net", name: "Net", page: "net.html", length: 6),
        ],
        sounds: [
            Sound(id: "music", name: "Music", file: "music.wav", at: 0),
            Sound(id: "signal", name: "Signal", file: "signal.wav", scene: "Net", at: 2),
        ],
        captions: [
            Caption(id: "pick", text: "You pick your chips.", scene: "Press", from: 1, to: 3),
            Caption(id: "bag", text: "The bag blocks a beam.", scene: "Net", from: 1, to: 3),
        ],
        captionsPage: "captions.html")

    /// The controls that every page of the start has.
    private let controls = Dictionary(
        uniqueKeysWithValues: ["Press", "Coil", "Net", ""].map {
            ($0, [Control(name: "size", label: "Size", type: .number, value: .number(50), min: 0, max: 100)])
        })

    private func changed(_ contents: Contents, _ change: (inout Contents) -> Void) -> Contents {
        var contents = contents
        change(&contents)
        return contents
    }

    /// Without `given` the agent wrote every field.
    private func merge(
        _ start: Contents, agent: Contents, user: Contents, given: Given? = nil, controls: [String: [Control]]? = nil,
        lengths: [String: Double] = [:]
    ) -> Merged {
        let all: Set = ["cutStart", "cutEnd", "values"]
        let given = given ?? Given(
            top: true, captionsValues: true, scenes: agent.scenes.map { _ in all }, sounds: agent.sounds.map { _ in all },
            things: agent.top.map { _ in all })
        return HandOver.merge(
            start: start, agent: agent, given: given, user: user, controls: controls ?? self.controls, lengths: lengths)
    }

    // MARK: Matching

    @Test func aFileWrittenAnewKeepsWhatIsTheUsers() {
        let start = changed(start) {
            $0.scenes[0].cutEnd = 1
            $0.scenes[2].values = ["size": .number(80)]
            $0.scenes.insert(SceneItem(id: "intro", name: "intro", clip: "/files/intro.mp4", length: 3), at: 1)
            $0.sounds[0].cutStart = 0.5
            $0.captions.append(Caption(id: "hello", text: "Hello!", scene: "intro", from: 0, to: 1))
            $0.captionsValues = ["size": .number(64)]
            $0.top = [Top(id: "logo", type: .picture, file: "/files/logo.png", x: 540, y: 200, width: 300, from: 0, to: 9)]
        }
        let agent = Contents(
            width: 1080, height: 1920, fps: 30, controls: start.controls,
            scenes: [
                SceneItem(name: "Press", page: "press.html", length: 4),
                SceneItem(name: "Coil", page: "coil.html", length: 7, overlap: 0.4),
                SceneItem(name: "Net", page: "net.html", length: 6),
            ],
            sounds: [
                Sound(name: "Music", file: "music.wav", at: 0),
                Sound(name: "Signal", file: "signal.wav", scene: "Net", at: 2),
            ],
            captions: [
                Caption(text: "You pick your chips.", scene: "Press", from: 1, to: 3),
                Caption(text: "The bag blocks a beam.", scene: "Net", from: 1, to: 3),
            ],
            captionsPage: "captions.html")
        let given = Given(top: false, captionsValues: false, scenes: [[], [], []], sounds: [[], []])
        #expect(
            merge(start, agent: agent, user: start, given: given)
                == Merged(contents: changed(start) { $0.scenes[2].length = 7 }, told: []))
    }

    @Test func aCutIsTakenAwayByWritingZero() {
        let start = changed(start) {
            $0.scenes[0].cutEnd = 1
            $0.scenes[1].cutEnd = 1
        }
        let agent = changed(start) {
            $0.scenes[0].cutEnd = 0
            $0.scenes[1].cutEnd = 0
        }
        let given = Given(top: false, captionsValues: false, scenes: [["cutEnd"], [], []], sounds: [[], []])
        let merged = merge(start, agent: agent, user: start, given: given)
        #expect(merged.contents.scenes.map(\.cutEnd) == [0, 1, 0])
        #expect(merged.told == [])
    }

    @Test func aThingOnTopIsRemovedOnlyFromAListThatIsThere() {
        let start = changed(start) {
            $0.top = ["logo", "badge"].map {
                Top(id: $0, type: .picture, file: "/files/\($0).png", x: 540, y: 200, width: 300, from: 0, to: 9)
            }
        }
        let withoutLogo = changed(start) { $0.top.removeFirst() }
        #expect(merge(start, agent: withoutLogo, user: start).contents.top.map(\.id) == ["badge"])

        let withoutTop = changed(start) { $0.top = [] }
        let given = Given(top: false, captionsValues: false, scenes: [[], [], []], sounds: [[], []])
        #expect(merge(start, agent: withoutTop, user: start, given: given).contents.top == start.top)
        #expect(merge(start, agent: withoutTop, user: start).contents.top == [])
    }

    @Test func aRenamedSceneKeepsWhatBelongsToIt() {
        let agent = changed(start) {
            $0.scenes[2].name = "Light net"
            $0.sounds[1].scene = "Light net"
            $0.captions[1].scene = "Light net"
        }
        let user = changed(start) { $0.sounds[0].scene = "Net" }
        let merged = merge(start, agent: agent, user: user, controls: [:])
        #expect(merged.contents.scenes.map(\.name) == ["Press", "Coil", "Light net"])
        #expect(merged.contents.sounds.map(\.scene) == ["Light net", "Light net"])
        #expect(merged.contents.captions.map(\.scene) == ["Press", "Light net"])
        #expect(merged.told == [])
    }

    // MARK: Merging

    @Test func theUsersEditsStay() {
        let agent = changed(start) {
            $0.scenes[2].length = 8
            $0.sounds[1].file = "signal-2.wav"
        }
        let user = changed(start) {
            $0.scenes[2].cutEnd = 1
            $0.scenes.swapAt(0, 1)
            $0.scenes[0].values = ["size": .number(80)]
            $0.captions[1].text = "The bag breaks the light."
            $0.sounds[1].volume = 0.5
        }
        let expected = changed(user) {
            $0.scenes[2].length = 8
            $0.sounds[1].file = "signal-2.wav"
        }
        #expect(merge(start, agent: agent, user: user) == Merged(contents: expected, told: []))
    }

    @Test func theUserWinsWhereBothChangedTheSame() {
        let agent = changed(start) {
            $0.sounds[0].volume = 0.3
            $0.scenes.swapAt(0, 2)
        }
        let user = changed(start) {
            $0.sounds[0].volume = 0.6
            $0.scenes.swapAt(0, 1)
        }
        #expect(
            merge(start, agent: agent, user: user)
                == Merged(
                    contents: user,
                    told: [
                        "scenes: The user changed the order too, and the user's order stays.",
                        "sound \"Music\": The user changed `volume` too, and the user's change stays.",
                    ]))
    }

    @Test func aColourOfTheUserAndANewControlAreBothThere() {
        let speed = Control(name: "speed", label: "Speed", type: .number, value: .number(1), min: 0, max: 2)
        let agent = changed(start) { $0.controls.append(speed) }
        let user = changed(start) { $0.controls[0].value = .text("#00ff00") }
        let merged = merge(start, agent: agent, user: user)
        #expect(merged == Merged(contents: changed(user) { $0.controls.append(speed) }, told: []))
    }

    @Test func aSceneThatOneRemovedStaysAway() {
        let agent = changed(start) {
            $0.scenes[0].length = 3
            $0.sounds.append(Sound(name: "Key", file: "key.wav", scene: "Press", at: 1))
            $0.scenes.remove(at: 2)
            $0.sounds.remove(at: 1)
            $0.captions.remove(at: 1)
        }
        let user = changed(start) {
            $0.scenes.remove(at: 0)
            $0.captions.remove(at: 0)
            $0.captions.append(Caption(id: "mine", text: "Look!", scene: "Net", from: 1, to: 2))
        }
        let expected = changed(start) {
            $0.scenes = [$0.scenes[1]]
            $0.sounds = [$0.sounds[0]]
            $0.captions = []
        }
        #expect(
            merge(start, agent: agent, user: user)
                == Merged(
                    contents: expected,
                    told: [
                        "scene \"Press\": The user removed it, so it stays away with everything that belongs to it, and your "
                            + "changes to it were not taken over.",
                        "scene \"Net\": You removed it, so it is gone with everything that belongs to it, although the user "
                            + "had changed it or added something to it.",
                    ]))
    }

    @Test func aNewSceneGoesAfterTheOneItFollows() {
        func order(withNewAt place: Int, _ change: (inout [SceneItem]) -> Void) -> [String] {
            let agent = changed(start) {
                $0.scenes.insert(SceneItem(name: "New", page: "new.html", length: 2), at: place)
            }
            return merge(start, agent: agent, user: changed(start) { change(&$0.scenes) }).contents.scenes.map(\.name)
        }
        #expect(order(withNewAt: 1) { $0.reverse() } == ["Net", "Coil", "Press", "New"])
        #expect(order(withNewAt: 0) { $0.reverse() } == ["New", "Net", "Coil", "Press"])
        #expect(order(withNewAt: 2) { $0 = [$0[2], $0[0]] } == ["Net", "Press", "New"])
    }

    // MARK: Edits that no longer fit

    @Test func aValueOutsideItsControlIsDropped() {
        var controls = controls
        controls["Net"]?[0].max = 70
        controls["Coil"]?[0].max = 70
        let user = changed(start) {
            $0.scenes[1].values = ["size": .number(70)]
            $0.scenes[2].values = ["size": .number(80)]
        }
        #expect(
            merge(start, agent: start, user: user, controls: controls)
                == Merged(
                    contents: changed(user) { $0.scenes[2].values = [:] },
                    told: [
                        "scene \"Net\": The value of the control \"size\" was dropped, since the control does not take it."
                    ]))
    }

    @Test func aCutThatLeavesTooLittleIsDropped() {
        let agent = changed(start) {
            $0.scenes[0].length = 2.3
            $0.scenes[1].length = 2.2
        }
        let user = changed(start) {
            $0.scenes[0].cutEnd = 1.8
            $0.scenes[1].cutEnd = 1.8
        }
        let merged = merge(start, agent: agent, user: user)
        #expect(merged.contents.scenes.map(\.cutEnd) == [1.8, 0, 0])
        #expect(
            merged.told == ["scene \"Coil\": The user's cuts were dropped, since less than 0.5 seconds would be left."])
    }

    @Test func cutsThatLeaveNothingOfASoundAreDropped() {
        let user = changed(start) {
            for index in 0..<2 { ($0.sounds[index].cutStart, $0.sounds[index].cutEnd) = (1, 1) }
        }
        let merged = merge(start, agent: start, user: user, lengths: ["music.wav": 2.5, "signal.wav": 1.5])
        #expect(merged.contents == changed(user) { ($0.sounds[1].cutStart, $0.sounds[1].cutEnd) = (0, 0) })
        #expect(
            merged.told == ["sound \"Signal\": The user's cuts were dropped, since nothing would be left of the sound."])
    }

    @Test func whatWouldStartAfterItsSceneIsDropped() {
        let agent = changed(start) { $0.scenes[2].length = 4 }
        let user = changed(start) {
            $0.scenes[0].cutEnd = 2
            $0.captions[0].from = 2.5
            $0.captions.append(Caption(id: "mine", text: "Look!", scene: "Net", from: 5, to: 6))
        }
        let merged = merge(start, agent: agent, user: user)
        #expect(merged.contents.captions == Array(user.captions.prefix(2)))
        #expect(
            merged.told == ["caption \"Look!\": It was dropped, since it would start after the new end of its scene."])
    }
}
