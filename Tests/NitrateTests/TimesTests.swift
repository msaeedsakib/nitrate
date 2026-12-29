import Testing

@testable import Nitrate

struct TimesTests {
    private let video = Contents(
        width: 1080, height: 1920, fps: 60,
        scenes: [
            SceneItem(id: "press", name: "Press", length: 4.4),
            SceneItem(id: "coil", name: "Coil", length: 4.6, overlap: 0.4),
            SceneItem(id: "net", name: "Net", length: 6.2, overlap: 0.6),
            SceneItem(id: "brain", name: "Brain", length: 4.5, overlap: 0.6),
            SceneItem(id: "yours", name: "Yours", length: 3.6, overlap: 0.5),
        ],
        sounds: [
            Sound(id: "music", name: "Music", file: "music.wav", at: 0),
            Sound(id: "signal", name: "Signal", file: "signal.wav", scene: "Net", at: 4.95),
        ],
        captions: [Caption(id: "bag", text: "The bag briefly blocks a few beams.", scene: "Net", from: 3.6, to: 5.6)])

    private let lengths = ["music.wav": 30, "signal.wav": 0.9]

    /// Rounded to a millionth of a second, since sums of times are never quite exact.
    private func times(_ things: [Placed]) -> [String: [Double]] {
        Dictionary(uniqueKeysWithValues: things.map { ($0.id, [$0.start, $0.end, $0.skip].map(rounded)) })
    }

    private func rounded(_ t: Double) -> Double {
        (t * 1_000_000).rounded() / 1_000_000
    }

    // MARK: Scenes

    @Test func scenesFollowEachOtherWithTheirOverlap() {
        let found = Times(video)
        #expect(
            times(found.scenes) == [
                "press": [0, 4.4, 0], "coil": [4, 8.6, 0], "net": [8, 14.2, 0], "brain": [13.6, 18.1, 0],
                "yours": [17.6, 21.2, 0],
            ])
        #expect(rounded(found.length) == 21.2)
    }

    @Test func theLaterSceneLiesOnTop() {
        let found = Times(video)
        #expect(found.scenes(at: 4.2).map(\.id) == ["press", "coil"])
        #expect(found.scene(startingFor: 4.2)?.id == "coil")
    }

    @Test func theOverlapOfTheFirstSceneCountsOnlyElsewhere() {
        var video = video
        video.scenes = [video.scenes[1], video.scenes[0]]
        #expect(times(Times(video).scenes) == ["coil": [0, 4.6, 0], "press": [4.6, 9, 0]])
        video.scenes.swapAt(0, 1)
        #expect(times(Times(video).scenes) == ["press": [0, 4.4, 0], "coil": [4, 8.6, 0]])
    }

    @Test func anOverlapIsNoLongerThanTheShorterScene() {
        var video = video
        video.scenes.removeLast(2)
        video.scenes[1].cutStart = 4.2
        #expect(times(Times(video).scenes) == ["press": [0, 4.4, 0], "coil": [4, 4.4, 4.2], "net": [4, 10.2, 0]])
        #expect(video.scenes[2].overlap == 0.6)
    }

    // MARK: What belongs to scenes and to the video

    @Test func theWorkedExample() {
        var video = video
        video.scenes[2].cutEnd = 1
        let found = Times(video, lengths: lengths)
        #expect(
            times(found.scenes) == [
                "press": [0, 4.4, 0], "coil": [4, 8.6, 0], "net": [8, 13.2, 0], "brain": [12.6, 17.1, 0],
                "yours": [16.6, 20.2, 0],
            ])
        #expect(rounded(found.length) == 20.2)
        #expect(times(found.sounds) == ["music": [0, 20.2, 0], "signal": [12.95, 13.2, 0]])
        #expect(times(found.captions) == ["bag": [11.6, 13.2, 0]])
        #expect(found.sounds.map(\.fades) == [true, false])
    }

    @Test func aCutAtTheStartTakesAwayWhatLayInIt() {
        var video = video
        video.scenes[2].cutStart = 1
        video.sounds = [
            Sound(id: "within", name: "Net lights up", file: "signal.wav", scene: "Net", at: 0.4, cutStart: 0.1),
            Sound(id: "gone", name: "Time stops", file: "signal.wav", scene: "Net", at: 0.05),
            Sound(id: "after", name: "Signal", file: "signal.wav", scene: "Net", at: 4.95),
        ]
        #expect(
            times(Times(video, lengths: lengths).sounds) == ["within": [8, 8.2, 0.7], "after": [11.95, 12.85, 0]])
    }

    @Test func aSoundRunsOnAfterItsUncutScene() {
        var video = video
        video.sounds[1].at = 6
        #expect(times(Times(video, lengths: lengths).sounds)["signal"] == [14, 14.9, 0])
    }

    @Test func musicStaysWhenASceneIsRemoved() {
        var video = video
        video.sounds[0].at = 5
        video.scenes.removeFirst()
        #expect(times(Times(video, lengths: ["music.wav": 3]).sounds)["music"] == [5, 8, 0])
    }

    @Test func aSoundThatWouldPlayOnFades() {
        var video = video
        video.sounds = [
            Sound(id: "long", name: "Music", file: "music.wav", at: 0),
            Sound(id: "last", name: "Got it", file: "signal.wav", scene: "Yours", at: 2.5),
            Sound(id: "before", name: "Bag lands", file: "signal.wav", scene: "Yours", at: 0.4),
        ]
        #expect(Times(video, lengths: lengths).sounds.map(\.fades) == [true, false, false])
        video.scenes[4].cutEnd = 0.5
        #expect(Times(video, lengths: lengths).sounds.map(\.fades) == [true, true, false])
    }

    // MARK: Whole frames

    @Test func timesSnapToWholeFrames() {
        #expect(Frames.snap(1.02, fps: 30) == 31.0 / 30)
        #expect(Frames.snap(1.02, fps: 60) == 61.0 / 60)
        #expect(Frames.snap(4.4, fps: 60) == 4.4)

        var video = video
        video.scenes[1].overlap = 0
        let found = Times(video)
        #expect(found.scenes(at: 263.0 / 60).map(\.id) == ["press"])
        #expect(found.scenes(at: 264.0 / 60).map(\.id) == ["coil"])
    }

    @Test func aLengthHasWholeFrames() {
        #expect(Frames.count(21.2, fps: 60) == 1272)
        #expect(Frames.count(4.4, fps: 60) == 264)
        #expect(Frames.count(Times(video).length, fps: 60) == 1272)
    }
}
