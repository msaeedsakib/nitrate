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
}
