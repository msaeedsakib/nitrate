import CoreGraphics
import Foundation
import ImageIO

/// The form of a posted video while it is open: one of its posts as it is on YouTube, and what the user has changed and not
/// sent yet.
@MainActor @Observable
final class PostedForm {
    let video: UUID
    /// What the user has changed. Fields that are as on YouTube are not set.
    private(set) var changes = Form()
    /// Nothing until YouTube was read. Then the fields can be changed.
    private(set) var remote: Remote?
    private(set) var isReading = false
    /// The thumbnail YouTube shows.
    private(set) var picture: CGImage?
    /// Why YouTube could not be read.
    private(set) var notRead: String?
    /// Why not everything was sent.
    private(set) var notSent: String?
    private(set) var wasSent = false

    /// The ID of the post that was picked, or nothing for the newest one.
    private var picked: String?
    private var sending: Task<Void, Never>?
    @ObservationIgnored private let editor: PostEditor

    init(video: UUID, editor: PostEditor) {
        (self.video, self.editor) = (video, editor)
    }

    var post: Post? {
        let posts = editor.library.video(video)?.posts ?? []
        return posts.first { $0.id == picked } ?? posts.last
    }

    var isChanged: Bool { changes != Form() }
    var isSending: Bool { sending != nil }

    var values: FormValues { changes.values(over: known) }
    var problems: [FormProblem] { changes.problems(over: known) }
    /// Whether sending the changes makes the video public at once.
    var goesPublicNow: Bool {
        func isPublic(_ values: FormValues) -> Bool { values.visibility == .public && values.when == .now }
        return isPublic(values) && !isPublic(known)
    }

    private var known: FormValues { remote?.values ?? post?.values ?? FormValues() }

    /// Shows another post. What was changed on the one before is dropped.
    func pick(_ post: String) {
        drop()
        (picked, remote, picture) = (post, nil, nil)
    }

    func change(_ change: (inout Form) -> Void) {
        // The changes are for this post, also when a newer one comes.
        picked = post?.id
        change(&changes)
        // While changes are being sent, what is known is about to be something else.
        if sending == nil { changes.drop(sameAs: known) }
        (notSent, wasSent) = (nil, false)
    }

    /// Drops what was not sent, and stops sending.
    func drop() {
        sending?.cancel()
        (changes, notSent, wasSent) = (Form(), nil, false)
    }

    /// Reads the post from YouTube. What the user has changed stays.
    func read() async {
        guard let post else { return }
        (remote, notRead, isReading) = (nil, nil, true)
        defer { if !Task.isCancelled { isReading = false } }
        do {
            show(try await editor.read(post, of: video), of: post)
            await loadPicture()
        } catch _ where Task.isCancelled {
        } catch YouTubeProblem.signInLost {
            // The channel says so.
        } catch YouTubeProblem.offline {
            notRead = "Nitrate can’t reach YouTube. Check your internet connection to edit this post."
        } catch {
            notRead = "Nitrate can’t load this post for editing. \(error.localizedDescription)"
        }
    }

    func send() {
        guard sending == nil, let post else { return }
        let (changes, values) = (changes, values)
        (notSent, wasSent) = (nil, false)
        sending = Task {
            defer { sending = nil }
            do {
                let now = try await editor.send(changes, to: post, of: video)
                try Task.checkCancellation()
                // A text that was being written anew can have come meanwhile.
                self.changes.drop(sameAs: values)
                wasSent = !isChanged
                await show(now, afterSending: changes, to: post)
            } catch _ where Task.isCancelled {
            } catch {
                // What did get through is no longer a change then.
                if let now = try? await editor.read(post, of: video) { show(now, of: post) }
                if Task.isCancelled { return }
                if self.post?.deleted == true { return remote = nil }
                if case YouTubeProblem.signInLost = error { return }
                let partly = (error as? NotSent)?.partly == true
                notSent =
                    (partly
                        ? "YouTube saved some changes. The rest are still here for you to try again."
                        : "Couldn’t send your changes. They’re still here.") + " \(error.localizedDescription)"
            }
        }
    }

    /// Shows the post as it is after the user or an agent has changed it. What the user has changed since stays.
    func show(_ now: Remote, afterSending sent: Form, to post: Post) async {
        show(now, of: post)
        // YouTube takes a while to show a new thumbnail.
        guard let path = sent.thumbnail, !editor.followUps.waiting(for: post.id).contains(.thumbnail),
            let folder = editor.library.video(video)?.folder
        else { return }
        let new = await SmallPicture.load(folder.appending(path: path), longest: 352)
        if self.post?.id == post.id { picture = new }
    }

    private func show(_ now: Remote?, of post: Post) {
        guard self.post?.id == post.id else { return }
        remote = now
        if let now { changes.drop(sameAs: now.values) }
    }

    private func loadPicture() async {
        guard let address = remote.flatMap({ YouTubeVideo.thumbnail(in: $0.parts) }),
            let data = try? await editor.youtube.picture(at: address),
            let source = CGImageSourceCreateWithData(data as CFData, nil)
        else { return }
        picture = SmallPicture.read(source, longest: 352)
    }
}
