import Foundation

/// A page of the window.
enum Page: Hashable, Codable, Sendable {
    case allVideos
    case other
    case channel(String)
    case channels
    case styles
    case connectAgent
    case newVideo(channel: String?)
    case video(UUID)
    case form(UUID)
    /// The form for posting a posted video again.
    case again(UUID)
}

/// The page the window shows and the parts of the app.
@MainActor @Observable
final class AppModel {
    let places: Places
    let library: Library
    let styles: Styles
    let pictures: Pictures
    let line: JobLine
    let agentServer: AgentServer
    let models: Models
    let media: MediaMaker
    let youtube: YouTube
    let channels: Channels
    let online = Online()
    let followUps: FollowUps
    let postEditor: PostEditor
    let updater: Updater
    /// Leaving a form with changes that were not sent to YouTube asks first.
    var page: Page {
        get { shownPage }
        set {
            if newValue == shownPage { return }
            guard postedForm?.isChanged == true else { return shownPage = newValue }
            Task {
                askedPage = newValue
                if await mayLeave() { shownPage = newValue }
                askedPage = nil
            }
        }
    }
    /// The page the user chose, while the window asks about changes that were not sent.
    private(set) var askedPage: Page?
    private var shownPage = Page.allVideos {
        didSet { (identityIsOpen, postedForm) = (false, nil) }
    }
    /// The open form of a posted video.
    var postedForm: PostedForm?
    /// Is told whether the user leaves changes behind that were not sent. While it is there the window asks.
    private var leaving: CheckedContinuation<Bool, Never>?
    var asksToLeave: Bool { leaving != nil }
    /// Whether the window asks because the app is about to be updated.
    private(set) var leavesToUpdate = false
    /// Whether the channel's page shows the fields of its identity. It starts with them when the channel has just been
    /// connected.
    var identityIsOpen = false
    var editor: Editor?
    /// Why the last edits could not be written.
    var notSaved: String?
    /// The user's files that could not be copied into a video, until its page is left.
    var notCopied: [UUID: [(file: URL, reason: String)]] = [:]
    /// Why no channel was connected.
    var notConnected: String?
    /// What a sign-in did, when the page that is open does not show it.
    var signedIn: String?
    /// Goes up when the settings have to show the Google API client.
    private(set) var clientAsked = 0
    /// Brings the main window to the front, over other apps too.
    @ObservationIgnored var comeToFront: () -> Void = {}
    @ObservationIgnored var showSettings: () -> Void = {}

    init(places: Places) {
        self.places = places
        library = Library(places: places)
        youtube = YouTube(places: places)
        channels = Channels(places: places, youtube: youtube)
        styles = Styles(places: places, library: library, channels: channels)
        pictures = Pictures(places: places, library: library)
        followUps = FollowUps(places: places, youtube: youtube, library: library, channels: channels, online: online)
        postEditor = PostEditor(youtube: youtube, library: library, channels: channels, followUps: followUps)
        line = JobLine(
            places: places, library: library, channels: channels, online: online,
            steps: [.save: SaveStep(), .upload: UploadStep(youtube: youtube)])
        agentServer = AgentServer(port: places.port)
        models = Models(places: places)
        media = MediaMaker(places: places, google: models.google, library: library)
        updater = Updater(places: places)
        updater.mayReplace = { [weak self] in
            guard let self, await mayLeave(toUpdate: true) else { return false }
            editor?.session?.endWords()
            try editor?.session?.write()
            return true
        }
        library.gone.append { [weak self] id in
            if self?.postedForm?.video == id { self?.leave(true) }
            if [.video(id), .form(id), .again(id)].contains(self?.page) { self?.page = .allVideos }
        }
        library.moved.append { [weak self] id in
            if self?.page == .form(id), self?.library.video(id)?.owner == .other { self?.page = .video(id) }
        }
        library.moved.append { [weak self] id in self?.line.dropFailedUpload(of: id) }
        library.leaving.append { [weak self] id in await self?.line.cancelAll(of: id) }
        library.gone.append { [weak self] id in Task { await self?.line.cancelAll(of: id) } }
        library.beforeTakingIn.append { [weak self] id in
            if self?.editor?.video == id { self?.editor?.session?.save() }
        }
        library.takenIn.append { [weak self] id in
            if self?.editor?.video == id { self?.editor?.takeVersion() }
        }
        line.beforeCloning = { [weak self] id in
            if self?.editor?.video == id { try self?.editor?.session?.write() }
        }
        line.posted = { [weak self, unowned line, followUps] job, post in
            if self?.page == .again(job.video) { self?.page = .form(job.video) }
            guard let form = job.form, let channel = job.channel else { return }
            let thumbnail = form.thumbnail.map { FollowUp.thumbnail(path: line.folder(of: job).appending(path: $0).path) }
            let steps = [thumbnail].compactMap(\.self) + form.playlists.map(FollowUp.playlist)
            followUps.add(steps, for: post, of: job.video, channel: channel)
        }
        line.abandoned = { [followUps] job in
            guard let address = job.address, let size = job.size, let channel = job.channel else { return }
            followUps.add([.endUpload(address: address, size: size)], for: nil, of: job.video, channel: channel)
        }
        channels.removing.append { [line, followUps] id in
            await line.cancelUploads(to: id)
            followUps.dropParts(for: id)
            await followUps.finish(of: id, within: .seconds(10))
        }
    }

    /// Goes on with everything that was not finished when the app ended.
    func resume() {
        line.resume()
        media.resume()
        followUps.resume()
    }

    /// Whether the window may go away or show something else. While a form has changes that were not sent to YouTube it asks the
    /// user, and drops them on yes. A second question while the first one stands counts as no.
    func mayLeave(toUpdate: Bool = false) async -> Bool {
        guard postedForm?.isChanged == true else { return true }
        if asksToLeave { return false }
        leavesToUpdate = toUpdate
        comeToFront()
        return await withCheckedContinuation { leaving = $0 }
    }

    /// The answer to `mayLeave`.
    func leave(_ leaves: Bool) {
        if leaves { postedForm?.drop() }
        leaving?.resume(returning: leaves)
        leaving = nil
    }

    /// Gives up looking for an update or updating, and with it the question whether the app may leave.
    func stopUpdate() {
        updater.stop()
        if asksToLeave, leavesToUpdate { leave(false) }
    }

    /// Has the user connect a channel, or sign in again to one that is there.
    func connectChannel(again before: Channel? = nil) async {
        do {
            let connected = try await channels.connect()
            let name = channels.channel(connected.id)?.name ?? ""
            if let before, before.id != connected.id {
                signedIn = "You chose “\(name)” at Google. The sign-in for “\(before.name)” hasn’t changed."
            } else if case .renewed = connected {
                signedIn = "You’re signed in to “\(name)” again."
            }
            if case .renewed = connected {} else if await mayLeave() {
                page = .channel(connected.id)
                identityIsOpen = channels.channel(connected.id)?.identity == nil
            }
        } catch ConnectProblem.noClient {
            clientAsked += 1
            return showSettings()
        } catch is CancellationError {
            return
        } catch {
            notConnected = error.localizedDescription
        }
        comeToFront()
    }
}
