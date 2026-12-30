import Foundation
import MCP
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

/// Writes down whose turn it is. Its saves make no file and last until the test opens it.
@MainActor
private final class Turns: JobStep {
    let upload: UploadStep
    var isOpen = false
    private(set) var log: [String] = []

    init(upload: UploadStep) { self.upload = upload }

    func run(_ job: Job, line: JobLine) async throws {
        log.append(job.place?.lastPathComponent ?? "upload")
        if job.type == .upload { return try await upload.run(job, line: line) }
        while !isOpen { try await Task.sleep(for: .milliseconds(10)) }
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
    private func makeVideo(for owner: Owner? = nil) throws -> UUID {
        let id = try library.create(NewVideo(name: "Steam", owner: owner ?? kettle, kind: .short, shape: .vertical)).id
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

    // MARK: Interruptions

    /// One that tries again almost at once, in place of after 30 seconds.
    private func quickOnline() -> Online {
        let online = Online()
        online.pause = .milliseconds(50)
        return online
    }

    private func wait(until done: () -> Bool) async throws {
        let limit = ContinuousClock.now + .seconds(30)
        while !done() {
            try #require(ContinuousClock.now < limit)
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    /// The parts that were sent, as in `bytes 0-262143/900000`. A question has a star in place of the first two numbers.
    private var ranges: [String] {
        google.requests.filter { $0.method == "PUT" }.compactMap { $0.headers["content-range"] }
    }

    private var uploadsStarted: Int {
        google.requests.count { $0.method == "POST" && $0.path.hasPrefix("/upload/") }
    }

    /// macOS says nothing about this break, since the Mac keeps its connection.
    @Test func afterABreakAnUploadGoesOnWhereItStopped() async throws {
        let sent = home.appending(path: "sent.mp4")
        let step = Keeping(step: UploadStep(youtube: youtube, partSize: 256 << 10), place: sent)
        let line = JobLine(
            places: places, library: library, channels: channels, online: quickOnline(), steps: [.upload: step])
        google.behavior.cutsUploadAt = 300_000
        let job = try line.upload(makeVideo(), form: FormValues(title: "Why kettles sing"))
        try await wait { line.jobs.first?.waitsFor == .internet }
        google.behavior.breaksOff = false
        guard case .done = await line.outcome(of: job.id) else { throw Failed(outcome: .cancelled) }

        #expect(try google.videos.map(\.file) == [Data(contentsOf: sent)])
        #expect(uploadsStarted == 1)
        let starts = ranges.map { $0.prefix { $0 != "-" && $0 != "/" } }
        #expect(starts.prefix(2) == ["bytes 0", "bytes 262144"])
        // It may have asked more than once before the connection was back.
        #expect(starts.dropFirst(2).drop { $0 == "bytes *" }.first == "bytes 300000")
        #expect(starts.count { $0 == "bytes 0" } == 1)
    }

    @Test func anUploadYouTubeNoLongerKnowsStartsAgain() async throws {
        let step = UploadStep(youtube: youtube, partSize: 256 << 10, pauses: [.milliseconds(10)])
        let line = JobLine(
            places: places, library: library, channels: channels, online: quickOnline(), steps: [.upload: step])
        let id = try makeVideo()
        google.behavior.cutsUploadAt = 300_000
        let job = try line.upload(id, form: FormValues(title: "Why kettles sing"))
        try await wait { line.jobs.first?.waitsFor == .internet }
        google.forgetUploads()
        google.behavior.breaksOff = false
        guard case .done = await line.outcome(of: job.id) else { throw Failed(outcome: .cancelled) }
        #expect(uploadsStarted == 2)
        #expect(google.videos.map(\.id) == library.video(id)?.posts.map(\.id))
        #expect(google.videos.count == 1)
    }

    /// The app ends in the middle of an upload, or right after the whole file has arrived.
    @Test(arguments: [300_000, .max])
    func anUploadGoesOnWhenTheAppOpensAgain(arrived: Int) async throws {
        let step = UploadStep(youtube: youtube, partSize: 256 << 10)
        let ended = JobLine(places: places, library: library, channels: channels, steps: [.upload: step])
        let id = try makeVideo()
        google.behavior.cutsUploadAt = arrived
        let job = try ended.upload(id, form: FormValues(title: "Why kettles sing"))
        try await wait { ended.jobs.first?.waitsFor == .internet }
        // As an app leaves it that ends while it uploads.
        ended.change(job.id) { ($0.state, $0.waitsFor) = (.uploading, nil) }
        google.behavior.breaksOff = false
        let before = ranges.count

        let line = JobLine(places: places, library: library, channels: channels, steps: [.upload: step])
        line.resume()
        guard case .done = await line.outcome(of: job.id) else { throw Failed(outcome: .cancelled) }
        #expect(uploadsStarted == 1)
        #expect(ranges[before].hasPrefix("bytes */"))
        #expect(arrived == .max ? ranges.count == before + 1 : ranges[before + 1].hasPrefix("bytes 300000-"))
        #expect(google.videos.count == 1)
        #expect(library.video(id)?.posts.map(\.id) == google.videos.map(\.id))
        #expect(library.video(id)?.status == .posted)
    }

    @Test func anUploadThatWaitedForItsSignInGoesFirst() async throws {
        let turns = Turns(upload: UploadStep(youtube: youtube))
        let line = JobLine(
            places: places, library: library, channels: channels, steps: [.upload: turns, .save: turns])
        let id = try makeVideo()
        google.revoke("UCmadeup-kettle")
        await #expect(throws: YouTubeProblem.self) { _ = try await self.youtube.playlists(of: "UCmadeup-kettle") }
        for name in ["1.mp4", "2.mp4"] { try line.save(id, to: home.appending(path: name)) }
        try line.upload(id, form: FormValues(title: "Why kettles sing"))
        try await wait { turns.log.count == 1 }
        #expect(line.jobs.map(\.waitsFor) == [nil, nil, .signIn])

        _ = try await channels.connect()
        #expect(line.jobs.map(\.waitsFor) == [nil, nil, nil])
        #expect(turns.log.count == 1)
        turns.isOpen = true
        try await wait { line.jobs.isEmpty }
        #expect(turns.log == ["1.mp4", "upload", "2.mp4"])
        #expect(library.video(id)?.posts.count == 1)
    }

    // MARK: Cancelling

    @Test func aVideoThatArrivesDuringTheCancelIsDeletedOnYouTube() async throws {
        let id = try makeVideo()
        try library.setForm(id) { $0.title = "Why kettles sing" }
        let before = library.video(id)
        let model = AppModel(places: places)
        google.behavior.saysLate = .seconds(5)
        let job = try model.line.upload(id, form: form(of: id))
        try await wait { google.videos.count == 1 }
        google.behavior.saysLate = .zero
        await model.line.cancel(job.id)
        #expect(model.line.jobs.isEmpty)
        try await wait { google.videos.isEmpty }
        #expect(model.library.video(id) == before)
        #expect(before?.status == .ready)
    }

    @Test(arguments: [false, true])
    func aCancelWithoutInternetReachesYouTubeLater(theAppOpensAgain: Bool) async throws {
        let id = try makeVideo()
        var model = AppModel(places: places)
        model.online.pause = .milliseconds(50)
        google.behavior.cutsUploadAt = .max
        let job = try model.line.upload(id, form: FormValues(title: "Why kettles sing"))
        try await wait { model.line.jobs.first?.waitsFor == .internet }
        await model.line.cancel(job.id)
        #expect(model.line.jobs.isEmpty)
        let before = google.requests.count
        try await wait { google.requests.count > before }
        #expect(google.videos.count == 1)

        if theAppOpensAgain {
            model.online.tryAgain = []
            model = AppModel(places: places)
            google.behavior.breaksOff = false
            model.resume()
        } else {
            google.behavior.breaksOff = false
        }
        try await wait { google.videos.isEmpty }
        #expect(model.library.video(id)?.status == .ready)
    }

    @Test func aCancelledSecondUploadLeavesTheVideoPosted() async throws {
        let id = try makeVideo()
        let model = AppModel(places: places)
        model.online.pause = .milliseconds(50)
        let first = try model.line.upload(id, form: FormValues(title: "Why kettles sing"))
        guard case .done = await model.line.outcome(of: first.id) else { throw Failed(outcome: .cancelled) }
        let posted = model.library.video(id)

        google.behavior.cutsUploadAt = .max
        let second = try model.line.upload(id, form: FormValues(title: "Why lids rattle"))
        try await wait { model.line.jobs.first?.waitsFor == .internet }
        #expect(google.videos.count == 2)
        await model.line.cancel(second.id)
        google.behavior.breaksOff = false
        try await wait { google.videos.count == 1 }
        #expect(model.library.video(id) == posted)
        #expect(posted?.status == .posted)
        #expect(posted?.posts.map(\.id) == google.videos.map(\.id))
    }

    @Test func removingAChannelCancelsItsUploads() async throws {
        google.behavior.picks = "UCmadeup-tram"
        _ = try await channels.connect()
        let (first, second) = (try makeVideo(), try makeVideo())
        let other = try makeVideo(for: .channel("UCmadeup-tram"))
        let model = AppModel(places: places)
        google.behavior.saysLate = .seconds(5)
        for id in [first, second, other] { try model.line.upload(id, form: FormValues(title: "Why kettles sing")) }
        try await wait { google.videos.count == 1 }
        google.behavior.saysLate = .zero

        try await model.channels.remove("UCmadeup-kettle")
        #expect(!google.videos.contains { $0.channel == "UCmadeup-kettle" })
        #expect(!model.line.jobs.contains { $0.video != other })
        #expect(try places.keychain.read("youtube-UCmadeup-kettle") == nil)
        #expect(model.library.video(first)?.status == .ready)
        try await wait { model.line.jobs.isEmpty }
        #expect(google.videos.map(\.channel) == ["UCmadeup-tram"])
    }

    // MARK: After an upload

    private let playlists = [
        Playlist(id: "PLUCmadeup-kettle-1", title: "Kitchen Sounds"),
        Playlist(id: "PLUCmadeup-kettle-2", title: "Small Machines"),
    ]

    /// Puts a picture into the video's folder and gives a form with it and two playlists.
    private func fullForm(for id: UUID) throws -> (form: FormValues, picture: Data) {
        let picture = try StandIn.picture(ratio: "9:16")
        try picture.write(to: #require(library.video(id)).folder.appending(path: "files/Kettle.jpg"))
        return (FormValues(title: "Why kettles sing", thumbnail: "files/Kettle.jpg", playlists: playlists), picture)
    }

    private var thumbnailsSent: Int { google.requests.count { $0.path == "/upload/youtube/v3/thumbnails/set" } }

    @Test func theThumbnailOfAShortWaitsUntilItIsProcessed() async throws {
        let (id, other) = (try makeVideo(), try makeVideo())
        let (form, picture) = try fullForm(for: id)
        let model = AppModel(places: places)
        model.followUps.processingPause = .milliseconds(20)
        google.behavior.isProcessing = true
        let first = try model.line.upload(id, form: form)
        guard case .done = await model.line.outcome(of: first.id) else { throw Failed(outcome: .cancelled) }
        try FileManager.default.removeItem(at: #require(model.library.video(id)?.thumbnail))

        let next = try model.line.upload(other, form: FormValues(title: "Why lids rattle"))
        guard case .done = await model.line.outcome(of: next.id) else { throw Failed(outcome: .cancelled) }
        let post = try #require(model.library.video(id)?.posts.first)
        try await wait { model.followUps.waiting(for: post.id) == [.thumbnail] }
        #expect(thumbnailsSent == 0)

        google.behavior.isProcessing = false
        try await wait { model.followUps.waiting(for: post.id).isEmpty }
        #expect(google.videos.first?.thumbnail == picture)
        #expect(thumbnailsSent == 1)
        #expect(model.library.video(id)?.posts.first?.undone == [])
    }

    @Test func followUpsThatWaitedForTheInternetAreDoneAfterANewStart() async throws {
        let id = try makeVideo()
        let (form, picture) = try fullForm(for: id)
        var model = AppModel(places: places)
        model.online.pause = .milliseconds(50)
        // As if the internet went away right after the video had arrived.
        let posted = model.line.posted
        model.line.posted = { [google] in
            google.behavior.breaksOff = true
            posted($0, $1)
        }
        let job = try model.line.upload(id, form: form)
        guard case .done = await model.line.outcome(of: job.id) else { throw Failed(outcome: .cancelled) }
        let post = try #require(model.library.video(id)?.posts.first)
        let before = google.requests.count
        try await wait { google.requests.count >= before + 3 }
        #expect(model.followUps.waiting(for: post.id) == [.thumbnail] + playlists.map(Undone.Part.playlist))

        model.online.tryAgain = []
        model = AppModel(places: places)
        google.behavior.breaksOff = false
        model.resume()
        try await wait { model.followUps.waiting(for: post.id).isEmpty }
        #expect(google.videos.map(\.thumbnail) == [picture])
        #expect(thumbnailsSent == 1)
        #expect(google.playlistEntries.map(\.playlist).sorted() == playlists.map(\.id))
        #expect(google.playlistEntries.allSatisfy { $0.video == post.id })
        #expect(model.library.video(id)?.posts.first?.undone == [])
    }

    @Test func aRefusedPlaylistIsMissingUntilItIsTriedAgain() async throws {
        let id = try makeVideo()
        let model = AppModel(places: places)
        google.behavior.lostPlaylists = [playlists[1].id]
        let job = try model.line.upload(id, form: fullForm(for: id).form)
        guard case .done = await model.line.outcome(of: job.id) else { throw Failed(outcome: .cancelled) }
        let post = try #require(model.library.video(id)?.posts.first?.id)
        try await wait { model.followUps.waiting(for: post).isEmpty }

        let missing = Undone.Part.playlist(playlists[1])
        let reason = "The playlist identified with the request's playlistId parameter cannot be found."
        let video = try #require(Library(places: places).video(id))
        #expect(video.status == .posted)
        #expect(video.posts.map(\.undone) == [[Undone(part: missing, reason: reason)]])
        #expect(google.playlistEntries.map(\.playlist) == [playlists[0].id])

        google.behavior.lostPlaylists = []
        await model.followUps.retry(missing, of: post, in: id)
        await model.followUps.retry(missing, of: post, in: id)
        #expect(model.library.video(id)?.posts.map(\.undone) == [[]])
        #expect(google.playlistEntries.map(\.playlist) == playlists.map(\.id))
    }

    // MARK: Posting again and by the agent

    @Test func postingAgainStartsWithWhatTheLastPostHad() async throws {
        let id = try makeVideo()
        let model = AppModel(places: places)
        func values(_ library: Library) throws -> FormValues {
            try #require(library.video(id)).formValues(on: model.channels.channel("UCmadeup-kettle"))
        }
        var form = try fullForm(for: id).form
        (form.description, form.tags, form.when) = ("Steam.", ["kettle"], .at(.now.addingTimeInterval(3600)))
        (form.madeForKids, form.tellSubscribers, form.licence) = (true, false, .creativeCommon)
        let first = try model.line.upload(id, form: form)
        guard case .done = await model.line.outcome(of: first.id) else { throw Failed(outcome: .cancelled) }
        let post = try #require(model.library.video(id)?.posts.first)
        try await wait { model.followUps.waiting(for: post.id).isEmpty }
        _ = try await model.postEditor.send(Form(title: "Why lids rattle", category: .id("27")), to: post, of: id)

        (form.title, form.category, form.when) = ("Why lids rattle", .id("27"), .now)
        #expect(try values(model.library) == form)
        try model.library.setForm(id) { $0.description = "Steam and a small hole." }
        form.description = "Steam and a small hole."
        #expect(try values(Library(places: places)) == form)

        let second = try model.line.upload(id, form: values(model.library))
        guard case .done = await model.line.outcome(of: second.id) else { throw Failed(outcome: .cancelled) }
        let video = try #require(model.library.video(id))
        #expect(video.posts.map(\.id) == google.videos.map(\.id))
        #expect(video.posts.map(\.values.description) == ["Steam.", "Steam and a small hole."])
        #expect(Set(video.posts.map(\.link)).count == 2)
        #expect(video.form == Form())
        #expect(try values(model.library) == form)
    }

    @Test func whatCannotBePostedLeavesTheFormAsItWas() async throws {
        let new = try library.create(NewVideo(name: "Lids", owner: kettle, kind: .short, shape: .vertical)).id
        let (id, other, waiting) = (try makeVideo(), try makeVideo(), try makeVideo())
        try library.move(other, to: .other)
        let model = AppModel(places: places)
        let tool = AgentTools.postVideo(model)
        func refuse(_ id: UUID, _ given: [String: Value], _ reasons: String...) async throws {
            let (form, jobs) = (model.library.video(id)?.form, model.line.jobs)
            let arguments = given.merging(["video": .string(id.uuidString), "description": "Steam."]) { $1 }
            let problem = await #expect(throws: ToolProblem.self) {
                try await tool.run(Arguments(values: arguments), ToolProgress())
            }
            for reason in reasons { #expect(problem?.message.contains(reason) == true, "\(problem?.message ?? "")") }
            #expect(model.library.video(id)?.form == form)
            #expect(model.line.jobs == jobs)
        }

        try await refuse(new, [:], "not made yet", "Enter a title")
        try await refuse(other, ["title": "Why kettles sing"], "is for \"Other\"")
        try await refuse(id, [:], "Enter a title")
        try model.library.setForm(id) { $0.title = "Why kettles sing" }
        try await refuse(
            id, ["title": .string(String(repeating: "a", count: 101)), "when": "2020-01-31T18:00"], "100 characters",
            "has passed")
        try await refuse(id, ["visibility": "unlisted", "when": "2100-01-31T18:00"], "Only public videos")
        try await refuse(id, ["thumbnail": "/nowhere.png"], "is not the absolute path of a picture")

        google.revoke("UCmadeup-kettle")
        try model.line.upload(waiting, form: FormValues(title: "Why kettles sing"))
        try await wait { model.line.jobs.first?.waitsFor == .signIn }
        try await refuse(waiting, ["title": "Why lids rattle"], "already has an upload")

        try await model.channels.remove("UCmadeup-kettle")
        try await refuse(id, [:], "was removed")
        #expect(google.videos.isEmpty)
    }

    private struct Failed: Error {
        let outcome: JobOutcome
    }
}
