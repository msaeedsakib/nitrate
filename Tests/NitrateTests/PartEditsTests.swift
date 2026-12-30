import Testing

@testable import Nitrate

struct PartEditsTests {
    /// Press runs from 0 to 4.4 seconds, Coil from 4 to 7.6, Net from 7 to 13.2.
    private let video = Contents(
        width: 1080, height: 1920, fps: 60,
        scenes: [
            SceneItem(id: "press", name: "Press", length: 4.4),
            SceneItem(id: "coil", name: "Coil", length: 4.6, overlap: 0.4, cutStart: 1),
            SceneItem(id: "net", name: "Net", length: 6.2, overlap: 0.6),
        ],
        sounds: [Sound(id: "music", name: "Music", file: "music.wav", at: 10)],
        captions: [Caption(id: "pick", text: "You pick your chips.", scene: "Press", from: 2.6, to: 4.1)])

    @Test func aCaptionBelongsToTheSceneItIsMovedInto() throws {
        var video = video
        video.place(.caption("pick"), at: 5)
        #expect(video.captions[0].scene == "Coil")
        #expect(video.captions[0].from == 2)
        let shown = try #require(Times(video).captions.first)
        #expect(abs(shown.start - 5) < Frames.tolerance)
        #expect(abs(shown.end - 6.5) < Frames.tolerance)
    }

    @Test func aCaptionAddedInAnOverlapBelongsToTheLaterScene() throws {
        var video = video
        _ = video.addCaption("Now", at: 7.2)
        #expect(video.captions[1].scene == "Net")
        #expect(abs(video.captions[1].from - 0.2) < Frames.tolerance)
        #expect(abs(video.captions[1].to - 2.2) < Frames.tolerance)
    }

    @Test(arguments: [(3.2, "Net"), (3.21, nil)])
    func aSoundLongerThanWhatIsLeftBelongsToTheVideo(length: Double, scene: String?) throws {
        var video = video
        _ = video.addSound("/files/hit.wav", name: "Hit", length: length, at: 10)
        #expect(video.sounds[1].scene == scene)
        #expect(try #require(Times(video).sounds.last).start == 10)
    }

    @Test func aSoundKeepsItsTimeWhenItsStartIsPulled() throws {
        var video = video
        let lengths = ["music.wav": 21.2]
        video.pull(.sound("music"), start: 11, lengths: lengths)
        #expect(video.sounds[0].at == 11)
        #expect(video.sounds[0].cutStart == 1)
        #expect(try #require(Times(video, lengths: lengths).sounds.first).skip == 1)
        video.pull(.sound("music"), start: 10, lengths: lengths)
        #expect(video == self.video)
    }

    /// At 6.5 there are 1.1 seconds left of Coil, and at 7.2 Net has begun.
    @Test func aNewPictureAndANewTextStartInTheMiddleForThreeSeconds() {
        var video = video
        _ = video.addTop(video.newPicture("/files/logo.png", at: 6.5))
        _ = video.addTop(video.newText("Look", at: 7.2))
        #expect(video.top.map(\.scene) == ["Coil", "Net"])
        for (thing, start) in zip(video.top, [3.5, 0.2]) {
            #expect((thing.x, thing.y) == (540, 960))
            #expect(abs(thing.from - start) < Frames.tolerance)
            #expect(abs(thing.to - start - 3) < Frames.tolerance)
        }
        #expect(video.top[0].width == 540)
        #expect(video.top[1].size == 72)
        #expect(video.top[1].font == "system-ui")
        #expect(video.top[1].color == "#ffffff")
    }

    /// The first frame of the caption is at 4.4167, when Press is over.
    @Test func aThingBetweenTwoFramesBelongsToTheSceneOfItsFirstFrame() {
        var video = video
        video.scenes[0].length = 4.41
        video.scenes[1].overlap = 0
        video.captions = [Caption(id: "late", text: "Now", from: 4.405, to: 6)]
        video.belongToScene(.caption("late"))
        #expect(video.captions[0].scene == "Coil")
        #expect(Times(video).captions.first?.plays(at: 265.0 / 60) == true)
    }
}
