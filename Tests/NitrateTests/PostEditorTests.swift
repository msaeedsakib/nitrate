import Foundation
import MCP
import StandIn
import Testing

@testable import Nitrate

@MainActor @Suite(.serialized)
final class PostEditorTests {
    private let home = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    private let google = StandIn()
    private let kettle = "UCmadeup-kettle"
    private let model: AppModel

    /// With a channel that is signed in to.
    init() async throws {
        let address = try await google.start()
        var places = Places(home: home)
        places.youtube = address
        places.signIn = address.appending(path: "auth")
        places.token = address.appending(path: "token")
        let channels = Channels(places: places, youtube: YouTube(places: places)) { page in
            Task { _ = try? await URLSession.shared.data(from: page) }
        }
        try channels.enterClient(id: "a client for the tests", secret: "its secret")
        _ = try await channels.connect()
        model = AppModel(places: places)
    }

    deinit {
        google.stop()
        try? FileManager.default.removeItem(at: home)
    }

    /// A Short that was posted with these values.
    private func posted(_ values: FormValues) async throws -> (video: UUID, post: Post) {
        let file = Data("not really a video".utf8)
        let upload = try await model.youtube.startUpload(values, language: "ur", size: Int64(file.count), for: kettle)
        let arrived = try await model.youtube.send(file, from: 0, of: Int64(file.count), to: upload, for: kettle)
        guard case .whole(let id) = arrived else { throw Missing() }
        let video = try model.library.create(
            NewVideo(name: "Steam", owner: .channel(kettle), kind: .short, shape: .vertical)
        ).id
        let post = Post(id: id, channel: kettle, values: values)
        try model.library.update(video) { ($0.posts, $0.status) = ([post], .posted) }
        return (video, post)
    }

    private func now(_ video: UUID) throws -> Post { try #require(model.library.video(video)?.posts.first) }

    private func onYouTube(_ post: Post) async throws -> Remote {
        let video = try #require(model.library.videos.first { $0.posts.contains { $0.id == post.id } })
        return try #require(try await model.postEditor.read(post, of: video.id))
    }

    @Test func aVideoThatIsGoneFromYouTubeIsMarkedAndStaysPosted() async throws {
        let (video, post) = try await posted(FormValues(title: "Why kettles sing"))
        google.behavior.failure = (500, "Backend error")
        await #expect(throws: YouTubeProblem.self) { _ = try await self.model.postEditor.read(post, of: video) }
        #expect(try !now(video).deleted)

        google.behavior.failure = nil
        google.delete(post.id)
        #expect(try await model.postEditor.read(post, of: video) == nil)
        #expect(try now(video).deleted)
        #expect(model.library.video(video)?.status == .posted)
    }

    /// The copy of a folder made in Finder holds the same posts.
    @Test func aPostIsChangedOnlyOnItsOwnVideo() async throws {
        let (video, post) = try await posted(FormValues(title: "Why kettles sing"))
        let copy = try model.library.create(
            NewVideo(name: "Steam copy", owner: .channel(kettle), kind: .short, shape: .vertical)
        ).id
        try model.library.update(copy) { ($0.posts, $0.status) = ([post], .posted) }
        #expect(model.library.videos.first?.id == copy)

        _ = try await model.postEditor.send(Form(title: "Why lids rattle"), to: post, of: video)
        #expect(try now(video).values.title == "Why lids rattle")
        google.delete(post.id)
        let form = PostedForm(video: video, editor: model.postEditor)
        await form.read()
        #expect(form.post?.deleted == true)
        #expect(try now(copy) == post)
    }

    @Test func whatChangedOnYouTubeMeanwhileStays() async throws {
        let (video, post) = try await posted(FormValues(title: "Why kettles sing", description: "Steam."))
        _ = try await onYouTube(post)
        google.set("description", in: "snippet", of: post.id, to: "Steam and a small hole.")
        google.set("defaultLanguage", in: "snippet", of: post.id, to: "fr")
        let remote = try await model.postEditor.send(Form(title: "Why lids rattle"), to: post, of: video)
        #expect(remote.values.title == "Why lids rattle")

        let snippet = try #require(try await onYouTube(post).parts["snippet"] as? [String: Any])
        #expect(snippet["title"] as? String == "Why lids rattle")
        #expect(snippet["description"] as? String == "Steam and a small hole.")
        #expect(snippet["defaultLanguage"] as? String == "fr")
        #expect(snippet["defaultAudioLanguage"] as? String == "ur")
        #expect(try now(video).values.description == "Steam and a small hole.")
    }

    @Test func aPartIsSentWithWhatTheFormDoesNotShow() async throws {
        let (video, post) = try await posted(FormValues(title: "Why kettles sing"))
        google.set("publicStatsViewable", in: "status", of: post.id, to: false)
        _ = try await model.postEditor.send(Form(licence: .creativeCommon), to: post, of: video)

        let request = try #require(google.requests.last { $0.method == "PUT" })
        #expect(request.query["part"] == "status")
        let body = try #require(try JSONSerialization.jsonObject(with: request.body) as? [String: Any])
        let status = try #require(body["status"] as? [String: Any])
        #expect(status["license"] as? String == "creativeCommon")
        #expect(status["embeddable"] as? Bool == true)
        #expect(status["publicStatsViewable"] as? Bool == false)
        #expect(status["privacyStatus"] as? String == "public")
    }

    private let soon = Date(timeIntervalSince1970: (Date.now.timeIntervalSince1970 + 3600).rounded())
    private let later = Date(timeIntervalSince1970: (Date.now.timeIntervalSince1970 + 7200).rounded())

    @Test func aDateIsOnlyForAVideoThatNeverWasPublic() async throws {
        let dated = Form(visibility: .public, when: .at(later))
        for values in [
            FormValues(title: "Why kettles sing", when: .at(soon)),
            FormValues(title: "Why lids rattle", visibility: .unlisted),
        ] {
            let (video, post) = try await posted(values)
            let remote = try await model.postEditor.send(dated, to: post, of: video)
            #expect(remote.values.when == .at(later))
            #expect(try now(video).goesPublic == later)
            #expect(try !now(video).everPublic)
        }

        let (video, post) = try await posted(FormValues(title: "Why spoons bend"))
        _ = try await model.postEditor.send(Form(visibility: .private), to: post, of: video)
        let before = google.requests.count { $0.method == "PUT" }
        await #expect(throws: PostEditor.Problem.dateFixed) {
            _ = try await self.model.postEditor.send(dated, to: post, of: video)
        }
        #expect(google.requests.count { $0.method == "PUT" } == before)
    }

    @Test func aScheduledVideoGoesPublicOnlyWhenItIsAskedTo() async throws {
        let (video, post) = try await posted(FormValues(title: "Why kettles sing", when: .at(soon)))
        _ = try await model.postEditor.send(Form(title: "Why lids rattle"), to: post, of: video)
        #expect(try await onYouTube(post).values.when == .at(soon))
        #expect(try !now(video).everPublic)

        _ = try await model.postEditor.send(Form(when: .now), to: post, of: video)
        let status = try #require(try await onYouTube(post).parts["status"] as? [String: Any])
        #expect(status["privacyStatus"] as? String == "public")
        #expect(status["publishAt"] == nil)
        #expect(try now(video).everPublic)
    }

    @Test func aReplacedThumbnailWinsOverOneThatStillWaits() async throws {
        let (video, post) = try await posted(FormValues(title: "Why kettles sing", thumbnail: "files/First.jpg"))
        let files = try #require(model.library.video(video)).folder.appending(path: "files")
        let second = try StandIn.picture(ratio: "1:1")
        try StandIn.picture(ratio: "9:16").write(to: files.appending(path: "First.jpg"))
        try second.write(to: files.appending(path: "Second.jpg"))
        model.followUps.processingPause = .milliseconds(20)
        google.behavior.isProcessing = true
        model.followUps.add(
            [.thumbnail(path: files.appending(path: "First.jpg").path)], for: post.id, of: video, channel: kettle)

        _ = try await model.postEditor.send(Form(thumbnail: "files/Second.jpg"), to: post, of: video)
        #expect(model.followUps.waiting(for: post.id) == [.thumbnail])
        #expect(google.videos.first?.thumbnail == nil)
        google.behavior.isProcessing = false
        let limit = ContinuousClock.now + .seconds(30)
        while !model.followUps.waiting(for: post.id).isEmpty {
            try #require(ContinuousClock.now < limit)
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(google.videos.first?.thumbnail == second)
        #expect(google.requests.count { $0.path == "/upload/youtube/v3/thumbnails/set" } == 1)
        #expect(try now(video).values.thumbnail == "files/Second.jpg")
    }

    @Test func aRefusedChangeStaysInTheForm() async throws {
        let (video, _) = try await posted(FormValues(title: "Why kettles sing"))
        let form = PostedForm(video: video, editor: model.postEditor)
        await form.read()
        form.change { $0.title = "Why lids rattle" }
        // The playlist gets through, and the title does not.
        form.change { $0.choose([Playlist(id: "PLUCmadeup-kettle-1", title: "Kitchen Sounds")], of: self.kettle) }
        google.behavior.refusesChanges = "The title is being tested."
        form.send()
        let limit = ContinuousClock.now + .seconds(30)
        while form.isSending {
            try #require(ContinuousClock.now < limit)
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(form.notSent?.hasSuffix("The title is being tested.") == true)
        #expect(form.changes == Form(title: "Why lids rattle"))
        #expect(form.values.title == "Why lids rattle")
        #expect(google.playlistEntries.map(\.playlist) == ["PLUCmadeup-kettle-1"])
        #expect(form.remote?.entries.keys.sorted() == ["PLUCmadeup-kettle-1"])
    }

    @Test func aTextThatComesWhileChangesAreSentStays() async throws {
        let (video, _) = try await posted(FormValues(title: "Why kettles sing", description: "Steam."))
        let form = PostedForm(video: video, editor: model.postEditor)
        await form.read()
        form.change { $0.title = "Why lids rattle" }
        form.send()
        form.change { $0.description = "Steam and a small hole." }
        let limit = ContinuousClock.now + .seconds(30)
        while form.isSending {
            try #require(ContinuousClock.now < limit)
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(form.remote?.values.title == "Why lids rattle")
        #expect(form.changes == Form(description: "Steam and a small hole."))
    }

    @Test func anAgentChangesOnlyTheFieldsAndThePostItNames() async throws {
        let (video, first) = try await posted(FormValues(title: "Why kettles sing", description: "Steam."))
        let (_, second) = try await posted(FormValues(title: "Why lids rattle"))
        try model.library.update(video) { $0.posts.append(second) }
        google.set("description", in: "snippet", of: first.id, to: "Steam and a small hole.")
        let tool = AgentTools.updateOnYouTube(model)
        func call(_ given: [String: Value]) async throws {
            let arguments = given.merging(["video": .string(video.uuidString), "post": .string(first.link.absoluteString)]) { $1 }
            _ = try await tool.run(Arguments(values: arguments), ToolProgress())
        }
        try await call(["title": "Why spoons bend"])
        let now = try await onYouTube(first).values
        #expect(now.title == "Why spoons bend")
        #expect(now.description == "Steam and a small hole.")
        #expect(try await onYouTube(second).values.title == "Why lids rattle")

        let before = google.requests.count
        let problem = await #expect(throws: ToolProblem.self) { try await call(["title": "Steam", "tell_subscribers": true]) }
        #expect(problem?.message.contains("subscribers") == true)
        #expect(google.requests.count == before)
    }

    private struct Missing: Error {}
}
