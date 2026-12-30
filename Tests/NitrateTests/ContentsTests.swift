import Foundation
import Testing

@testable import Nitrate

final class ContentsTests {
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    private func put(_ json: String) throws {
        try Data(json.utf8).write(to: folder.appending(path: "video.json"))
    }

    @Test func theExampleOfTheGuidanceIsReadAndWritten() throws {
        try put(Self.example)
        let contents = try Contents.read(folder)
        #expect(
            contents
                == Contents(
                    width: 1080, height: 1920, fps: 30,
                    controls: [Control(name: "accent", label: "Accent colour", type: .color, value: .text("#ffd166"))],
                    scenes: [
                        SceneItem(name: "Coin drops", page: "scenes/coin/index.html", length: 4.5),
                        SceneItem(name: "Inside", page: "scenes/inside/index.html", length: 6, overlap: 0.5),
                    ],
                    sounds: [
                        Sound(name: "Coin clink", file: "sounds/clink.wav", scene: "Coin drops", at: 1.2, volume: 0.8),
                        Sound(name: "Music", file: "sounds/music.wav", at: 0, volume: 0.4),
                    ],
                    captions: [Caption(text: "You press B4.", scene: "Coin drops", from: 0.3, to: 1.8)],
                    captionsPage: "captions/index.html"))

        try contents.write(to: folder)
        #expect(try Contents.read(folder) == contents)
        let written = try JSONDecoder().decode(JSON.self, from: Data(contentsOf: folder.appending(path: "video.json")))
        #expect(try written == JSONDecoder().decode(JSON.self, from: Data(Self.example.utf8)))
    }

    @Test func idsStayAndAreNotGivenAgain() {
        var contents = Contents(
            width: 1080, height: 1920, fps: 30,
            scenes: [
                SceneItem(name: "Press", length: 1), SceneItem(id: "s3", name: "Net", length: 1),
                SceneItem(id: "s3", name: "Net again", length: 1),
            ],
            captions: [Caption(text: "You pick your chips.", from: 0, to: 1)])
        contents.giveIDs()
        let ids = contents.scenes.map(\.id) + contents.captions.map(\.id)
        #expect(ids[1] == "s3")
        #expect(Set(ids).count == 4)
        #expect(ids[0].wholeMatch(of: /s[a-z0-9]{6}/) != nil)
        #expect(ids[3].wholeMatch(of: /c[a-z0-9]{6}/) != nil)

        contents.scenes.removeLast()
        contents.scenes.append(SceneItem(name: "Brain", length: 1))
        contents.giveIDs()
        #expect(Array(contents.scenes.map(\.id).prefix(2)) == Array(ids.prefix(2)))
        #expect(!contents.scenes[2].id.isEmpty)
        #expect(!ids.contains(contents.scenes[2].id))
    }

    @Test func missingIsToldFromStartingValues() throws {
        try put(
            """
            {
              "scenes": [{ "name": "Press" }, { "name": "Net", "cutStart": 0, "values": {} }],
              "sounds": [{ "name": "Music", "cutEnd": 0 }, { "name": "Signal" }],
              "top": []
            }
            """)
        #expect(
            try Given.read(folder)
                == Given(top: true, captionsValues: false, scenes: [[], ["cutStart", "values"]], sounds: [["cutEnd"], []]))

        try put(#"{ "captionsValues": {} }"#)
        #expect(try Given.read(folder) == Given(top: false, captionsValues: true, scenes: [], sounds: []))
    }

    private func problems(_ json: String) -> [ContentsProblem] {
        Contents.problems(in: Data(json.utf8), shape: .vertical)
    }

    @Test func everyMistakeIsFoundInItsPlace() {
        #expect(problems(Self.example) == [])
        let found = problems(
            """
            {
              "width": 1920, "height": 1080, "fps": 25,
              "scenes": [
                { "name": "Press", "length": 4.4 },
                { "name": "Net", "page": "net.html", "length": 0, "overlap": -0.1 },
                { "name": "Net", "page": "net.html", "length": "6" },
                { "name": "Intro", "clip": "/files/intro.mp4", "length": 2 }
              ],
              "sounds": [
                { "name": "Signal", "file": "signal.ogg", "scene": "Brain", "at": -1 },
                { "file": "music.wav" }
              ],
              "captions": [{ "text": "You pick your chips.", "scene": "Press", "from": 2, "to": 2 }]
            }
            """)
        #expect(
            found.map { "\($0.place): \($0.message)" } == [
                "video.json: `width` and `height` have to be 1080 and 1920, since the video is vertical.",
                "video.json: `fps` has to be 30 or 60.",
                "scene 1 \"Press\": `page` is missing.",
                "scene 2 \"Net\": `length` has to be more than 0.",
                "scene 2 \"Net\": `overlap` has to be 0 or more.",
                "scene 3 \"Net\": `length` has to be a number.",
                "scene 3 \"Net\": The name \"Net\" is used twice.",
                "sound 1 \"Signal\": `file` has to be a WAV, M4A or MP3 file, or an MP4 or MOV clip.",
                "sound 1 \"Signal\": `scene` is \"Brain\", but no scene has that name.",
                "sound 1 \"Signal\": `at` has to be 0 or more.",
                "sound 2: `name` is missing.",
                "sound 2: `at` is missing.",
                "caption 1 \"You pick your chips.\": `to` has to be later than `from`.",
            ])
    }

    @Test(arguments: [(-0.01, false), (0, true), (2, true), (2.01, false)])
    func aVolumeIsFromZeroToTwo(volume: Double, fits: Bool) {
        let found = problems(Self.example.replacing(#""volume": 0.4"#, with: #""volume": \#(volume)"#))
        #expect(found == (fits ? [] : [ContentsProblem(place: "sound 2 \"Music\"", message: "`volume` has to be from 0 to 2.")]))
    }

    @Test(arguments: [
        (#""type": "text""#, [#""""#, #""It is not stealing""#], ["5"]),
        (#""type": "number", "min": 0, "max": 100"#, ["0", "50", "100"], ["-0.1", "100.1", #""50""#]),
        (#""type": "color""#, [##""#ffd166""##, ##""#FFD166""##], [##""#fd6""##, #""ffd166""#, ##""#ffd166ff""##, #""red""#]),
        (#""type": "choice", "options": ["left", "right"]"#, [#""left""#, #""right""#], [#""up""#, "1"]),
        (#""type": "file""#, [#""/files/logo.png""#], [#""files/logo.png""#, "true"]),
    ])
    func aControlTakesWhatFitsItsType(type: String, fitting: [String], others: [String]) {
        func found(_ value: String) -> [ContentsProblem] {
            problems(
                Self.example.replacing(##""type": "color", "value": "#ffd166""##, with: "\(type), \"value\": \(value)"))
        }
        for value in fitting { #expect(found(value) == [], "\(value)") }
        for value in others { #expect(found(value).map(\.place) == ["control 1 \"accent\""], "\(value)") }
    }

    private static let example = """
        {
          "width": 1080, "height": 1920, "fps": 30,
          "controls": [
            { "name": "accent", "label": "Accent colour", "type": "color", "value": "#ffd166" }
          ],
          "scenes": [
            { "name": "Coin drops", "page": "scenes/coin/index.html", "length": 4.5 },
            { "name": "Inside", "page": "scenes/inside/index.html", "length": 6, "overlap": 0.5 }
          ],
          "sounds": [
            { "name": "Coin clink", "file": "sounds/clink.wav", "scene": "Coin drops", "at": 1.2, "volume": 0.8 },
            { "name": "Music", "file": "sounds/music.wav", "at": 0, "volume": 0.4 }
          ],
          "captions": [
            { "text": "You press B4.", "scene": "Coin drops", "from": 0.3, "to": 1.8 }
          ],
          "captionsPage": "captions/index.html"
        }
        """
}
