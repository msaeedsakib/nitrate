import Foundation
import StandIn
import Testing

@testable import Nitrate

/// Never ends by itself.
private struct Waiting: JobStep {
    func run(_ job: Job, line: JobLine) async throws { try await Task.sleep(for: .seconds(3600)) }
}

/// Uploads, and keeps the file that was sent, since the line removes it.
private struct Keeping: JobStep {
    let step: UploadStep
    let place: URL

    func run(_ job: Job, line: JobLine) async throws {
        try await step.run(job, line: line)
        try FileManager.default.copyItem(at: UploadStep.file(of: job, in: line), to: place)
    }
}

@MainActor @Suite(.serialized)
final class UploadTests {
    private let home = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    private let google = StandIn()
    private let kettle = Owner.channel("UCmadeup-kettle")
    private let places: Places
    private let youtube: YouTube
    private let channels: Channels
    private let library: Library

    /// With a channel that is signed in to.
    init() async throws {
        let address = try await google.start()
        var places = Places(home: home)
        places.youtube = address
        places.signIn = address.appending(path: "auth")
        places.token = address.appending(path: "token")
        self.places = places
        youtube = YouTube(places: places)
        library = Library(places: places)
        channels = Channels(places: places, youtube: youtube) { page in
            Task { _ = try? await URLSession.shared.data(from: page) }
        }
        try channels.enterClient(id: "a client for the tests", secret: "its secret")
        _ = try await channels.connect()
    }

    deinit {
        google.stop()
        try? FileManager.default.removeItem(at: home)
    }

    /// A made video of the channel. Every picture is noise, so that its file has several parts.
    private func makeVideo() throws -> UUID {
        let id = try library.create(NewVideo(name: "Steam", owner: kettle, kind: .short, shape: .vertical)).id
        let version = try #require(library.video(id)).versionFolder(1)
        try VersionFolder.make(version)
        try Data(
            """
            <!doctype html>
            <canvas width="270" height="480" style="position: absolute; width: 100%; height: 100%; inset: 0"></canvas>
            <script>
              const context = document.querySelector('canvas').getContext('2d')
              window.scene = {
                draw(t) {
                  const picture = context.createImageData(270, 480)
                  let last = Math.round(t * 1000) + 1
                  for (let i = 0; i < picture.data.length; i++) {
                    last = last * 48271 % 2147483647
                    picture.data[i] = i % 4 === 3 ? 255 : last % 256
                  }
                  context.putImageData(picture, 0, 0)
                }
              }
            </script>
            """.utf8
        ).write(to: version.appending(path: "noise.html"))
        let scene = SceneItem(id: "s1", name: "Steam", page: "noise.html", length: 0.5)
        try Contents(width: 1080, height: 1920, fps: 30, scenes: [scene]).write(to: version)
        try library.update(id) { ($0.current, $0.versions, $0.status) = (1, [VersionInfo(number: 1)], .ready) }
        return id
    }

    private func form(of id: UUID) throws -> FormValues {
        try #require(library.video(id)).formValues(on: channels.channel("UCmadeup-kettle"))
    }

    // MARK: The line

    @Test func whileAnUploadWaitsTheFormAndTheOwnerStay() async throws {
        let line = JobLine(places: places, library: library, channels: channels, steps: [.upload: Waiting()])
        let id = try makeVideo()
        try library.setForm(id) { $0.title = "Why kettles sing" }
        let job = try line.upload(id, form: form(of: id))
        #expect(job.form?.title == "Why kettles sing")

        #expect(throws: Library.Problem.uploading) { try library.setForm(id) { $0.title = "Steam" } }
        #expect(library.video(id)?.form.title == "Why kettles sing")
        let twice = try #require(throws: NotPostable.self) { try line.upload(id, form: form(of: id)) }
        #expect(twice.problems == [.queued])
        #expect(line.jobs.count == 1)
        #expect(throws: Library.Problem.cannotMove("Cancel the upload before moving this video.")) {
            try library.move(id, to: .other)
        }
        try library.update(id) { $0.name = "Lids" }

        await line.cancel(job.id)
        try library.setForm(id) { $0.title = "Steam" }
        #expect(library.video(id)?.status == .ready)
    }

    @Test func aVideoThatIsMovedLosesItsFailedUpload() async throws {
        let id = try makeVideo()
        let model = AppModel(places: places)
        try model.library.setForm(id) { $0.title = "Why kettles sing" }
        let form = model.library.video(id)?.form
        google.behavior.refusesUploads = "The user has exceeded the number of videos they may upload."
        let job = try model.line.upload(id, form: FormValues(title: "Why kettles sing"))
        _ = await model.line.outcome(of: job.id)
        #expect(model.line.failed(.upload, for: id) != nil)

        try model.library.move(id, to: .other)
        #expect(model.line.jobs.isEmpty)
        #expect(model.library.video(id)?.form == form)
    }

    @Test func aDateThatHasPassedStopsThePost() async throws {
        let line = JobLine(places: places, library: library, channels: channels, steps: [.upload: Waiting()])
        let id = try makeVideo()
        let passed = FormValues(title: "Why kettles sing", when: .at(.now.addingTimeInterval(-1)))
        let problem = try #require(throws: NotPostable.self) { try line.upload(id, form: passed) }
        #expect(problem.problems == [.datePassed])
        #expect(line.jobs.isEmpty)

        let ahead = FormValues(title: "Why kettles sing", when: .at(.now.addingTimeInterval(60)))
        let job = try line.upload(id, form: ahead)
        await line.cancel(job.id)
    }

    // MARK: What is sent

    @Test func everyFieldGoesWhereYouTubeHasIt() throws {
        let values = FormValues(
            title: "Why kettles sing", description: "Steam and a small hole.", tags: ["kettle", "tea time"],
            visibility: .unlisted, category: .id("27"), madeForKids: true, tellSubscribers: false, altered: true,
            paidPromotion: true, embedding: false, licence: .creativeCommon)
        var snippet: [String: Any] = [
            "title": "Why kettles sing", "description": "Steam and a small hole.", "tags": ["kettle", "tea time"],
        ]
        var expected: [String: Any] = [
            "status": [
                "privacyStatus": "unlisted", "selfDeclaredMadeForKids": true, "containsSyntheticMedia": true,
                "embeddable": false, "license": "creativeCommon", "publicStatsViewable": true,
            ] as [String: Any],
            "paidProductPlacementDetails": ["hasPaidProductPlacement": true],
        ]
        var bare = values
        bare.category = .leftToYouTube
        expected["snippet"] = snippet
        #expect(NSDictionary(dictionary: YouTubeVideo.body(bare, language: nil)) == NSDictionary(dictionary: expected))

        snippet.merge(["categoryId": "27", "defaultLanguage": "ur", "defaultAudioLanguage": "ur"]) { $1 }
        expected["snippet"] = snippet
        #expect(NSDictionary(dictionary: YouTubeVideo.body(values, language: "ur")) == NSDictionary(dictionary: expected))
    }

    @Test func aDateIsSentInUTCWithAPrivateVideo() throws {
        let date = try Date("2030-01-31T18:00:00+05:00", strategy: .iso8601)
        let body = YouTubeVideo.body(FormValues(title: "Steam", when: .at(date)), language: nil)
        let status = try #require(body["status"] as? [String: Any])
        #expect(status["privacyStatus"] as? String == "private")
        #expect(status["publishAt"] as? String == "2030-01-31T13:00:00Z")
    }

    // MARK: Uploading

    @Test func aVideoThatYouTubeHasIsPosted() async throws {
        try channels.setIdentity(Identity(about: "How kettles work.", language: "ur"), for: "UCmadeup-kettle")
        let sent = home.appending(path: "sent.mp4")
        // The smallest parts YouTube takes.
        let step = Keeping(step: UploadStep(youtube: youtube, partSize: 256 << 10), place: sent)
        let line = JobLine(places: places, library: library, channels: channels, steps: [.upload: step])
        let id = try makeVideo()
        try library.setForm(id) {
            $0.title = "Why kettles sing"
            $0.thumbnail = "files/Kettle.png"
            $0.visibility = .unlisted
            $0.tellSubscribers = false
        }
        let values = try form(of: id)
        let before = Date.now
        let outcome = await line.outcome(of: try line.upload(id, form: values).id)
        guard case .done = outcome else { throw Failed(outcome: outcome) }
        #expect(line.jobs.isEmpty)

        let video = try #require(Library(places: places).video(id))
        #expect(video.status == .posted)
        #expect(video.form == Form())
        #expect(video.thumbnail == video.folder.appending(path: "files/Kettle.png"))
        let post = try #require(video.posts.first)
        #expect(video.posts.count == 1)
        #expect(post.link.absoluteString == "https://youtu.be/\(post.id)")
        #expect(post.channel == "UCmadeup-kettle")
        #expect(post.values == values)
        #expect(before...Date.now ~= post.posted)

        let arrived = try #require(google.videos.first)
        #expect(google.videos.count == 1)
        #expect(arrived.id == post.id)
        #expect(arrived.channel == "UCmadeup-kettle")
        #expect(!arrived.tellsSubscribers)
        #expect(try arrived.file == Data(contentsOf: sent))
        #expect(google.requests.count { $0.method == "PUT" } > 2)
        let fields = try JSONSerialization.jsonObject(with: arrived.fields) as? NSDictionary
        #expect(fields == NSDictionary(dictionary: YouTubeVideo.body(values, language: "ur")))

        let next = try form(of: makeVideo())
        #expect(next.visibility == .unlisted)
        #expect(!next.tellSubscribers)
        #expect(next.title == "")
    }

    @Test func aRefusedUploadChangesNothing() async throws {
        let line = JobLine(
            places: places, library: library, channels: channels, steps: [.upload: UploadStep(youtube: youtube)])
        let id = try makeVideo()
        try library.setForm(id) { $0.title = "Why kettles sing" }
        let before = library.video(id)
        let reason = "The user has exceeded the number of videos they may upload."
        google.behavior.refusesUploads = reason
        let job = try line.upload(id, form: form(of: id))
        #expect(await line.outcome(of: job.id) == .failed(reason))
        #expect(line.failed(.upload, for: id)?.reason == reason)
        #expect(library.video(id) == before)
        #expect(channels.channel("UCmadeup-kettle")?.lastUpload == nil)

        google.behavior.refusesUploads = nil
        try library.setForm(id) { $0.title = "Why lids rattle" }
        try line.retry(job.id)
        #expect(line.failed(.upload, for: id) == nil)
        let again = try #require(line.jobs.first)
        guard case .done = await line.outcome(of: again.id) else { throw Failed(outcome: .cancelled) }
        #expect(library.video(id)?.posts.map(\.values.title) == ["Why lids rattle"])
    }

    private struct Failed: Error {
        let outcome: JobOutcome
    }
}
