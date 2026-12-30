import Testing

@testable import Nitrate

struct SceneEditsTests {
    private let video = Contents(
        width: 1080, height: 1920, fps: 60,
        scenes: [
            SceneItem(id: "press", name: "Press", length: 4.4),
            SceneItem(id: "coil", name: "Coil", length: 4.6, overlap: 0.4),
            SceneItem(id: "net", name: "Net", length: 6.2, overlap: 0.6),
        ],
        sounds: [
            Sound(id: "music", name: "Music", file: "music.wav", at: 0),
            Sound(id: "motor", name: "Motor", file: "motor.wav", scene: "Coil", at: 0.3),
            Sound(id: "signal", name: "Signal", file: "signal.wav", scene: "Net", at: 4.95),
        ],
        captions: [
            Caption(id: "bag", text: "The bag briefly blocks a few beams.", scene: "Net", from: 3.6, to: 5.6),
            Caption(id: "title", text: "Vending machines", from: 9, to: 11),
        ],
        top: [
            Top(id: "logo", type: .picture, file: "logo.png", x: 540, y: 960, width: 200, from: 0, to: 14),
            Top(id: "arrow", type: .picture, file: "arrow.png", x: 540, y: 960, width: 200, scene: "Net", from: 1, to: 2),
        ])

    @Test func aCutLeavesHalfASecondAndCanBePulledOut() throws {
        var video = video
        try video.cutScene("net", start: 0, end: 5.7)
        #expect(video.scenes[2].cutEnd == 5.7)
        try video.cutScene("net", start: 0, end: 6)
        #expect(video.scenes[2].cutEnd == 5.7)
        try video.cutScene("net", start: 0, end: 1)
        try video.cutScene("net", start: 9, end: 1)
        #expect(video.scenes[2].cutStart == 4.7)
        #expect(video.scenes[2].cutEnd == 1)
        #expect(video.scenes[2].length == 6.2)
        try video.cutScene("net", start: -3, end: 1)
        try video.cutScene("net", start: 0, end: -3)
        #expect(video == self.video)

        video.scenes[2].length = 0.4
        try video.cutScene("net", start: 0.1, end: 0)
        #expect(video.scenes[2].cutStart == 0)
    }

    /// 1.5 + 7.2 - 7.2 is not exactly 1.5.
    @Test func aStartThatIsPulledTooFarLeavesTheEndAsItIs() throws {
        var video = Contents(
            width: 1080, height: 1920, fps: 60, scenes: [SceneItem(id: "brain", name: "Brain", length: 4.5, cutEnd: 1.5)])
        var drag = TimelineDrag(
            thing: TimelineRow.Thing(selection: .scene("brain"), name: "Brain", start: 4.2, end: 7.2, cutEnd: 1.5),
            part: .start, fps: 60, scale: 100, length: 20, height: 100)
        drag.distance = 2.9
        try video.cutScene("brain", start: drag.cuts.start, end: drag.cuts.end)
        #expect(video.scenes[0].cutStart == 2.5)
        #expect(video.scenes[0].cutEnd == 1.5)
    }

    @Test func removingASceneTakesWhatBelongsToIt() throws {
        var video = video
        try video.removeScene("net")
        #expect(video.scenes.map(\.id) == ["press", "coil"])
        #expect(video.sounds.map(\.id) == ["music", "motor"])
        #expect(video.captions.map(\.id) == ["title"])
        #expect(video.top.map(\.id) == ["logo"])
    }

    @Test func theLastSceneStays() throws {
        var video = video
        try video.removeScene("press")
        try video.removeScene("net")
        let left = video
        #expect(throws: EditProblem.onlyScene) { try video.removeScene("coil") }
        #expect(video == left)
    }

    @Test func aMovedSceneKeepsItsOverlap() throws {
        var video = video
        try video.moveScene("coil", to: 0)
        #expect(video.scenes.map(\.id) == ["coil", "press", "net"])
        #expect(video.scenes.map(\.overlap) == [0.4, 0, 0.6])
        #expect(Times(video).scenes[0].start == 0)
        try video.moveScene("coil", to: 2)
        #expect(video.scenes.map(\.id) == ["press", "net", "coil"])
        #expect(video.scenes[2].overlap == 0.4)
        #expect(Times(video).scenes[0].start == 0)
    }

    @Test func aClipAddedTwiceHasTwoNamesAndMovesWhatFollowsByItsLength() throws {
        var video = video
        for _ in 1...2 { _ = video.addClip("/files/beach.mov", name: "Beach", length: 2.5, at: 2) }
        #expect(video.scenes.map(\.name) == ["Press", "Coil", "Beach 2", "Beach", "Net"])
        #expect(video.scenes.map(\.overlap) == [0, 0.4, 0, 0, 0.6])

        let (before, after) = (Times(self.video), Times(video))
        #expect(abs(after.scenes[4].start - before.scenes[2].start - 5) < Frames.tolerance)
        #expect(abs(after.length - before.length - 5) < Frames.tolerance)
        func start(_ id: String, _ times: Times) throws -> Double {
            try #require((times.sounds + times.captions + times.top).first { $0.id == id }).start
        }
        for id in ["signal", "bag", "arrow"] {
            #expect(abs(try start(id, after) - start(id, before) - 5) < Frames.tolerance)
        }
        for id in ["music", "motor", "title", "logo"] { #expect(try start(id, after) == start(id, before)) }
    }
}
