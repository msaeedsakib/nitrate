import Foundation
import StandIn
import Testing

@testable import Nitrate

@MainActor
final class ConnectingTests {
    private let home = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    private let google = StandIn()

    deinit {
        google.stop()
        try? FileManager.default.removeItem(at: home)
    }

    /// As the app has them after a start, with a client and a browser that goes where it is sent.
    private func channels(
        browser: @escaping @MainActor (URL) -> Void = { page in Task { _ = try? await URLSession.shared.data(from: page) } }
    ) async throws -> Channels {
        let address = try await google.start()
        var places = Places(home: home)
        places.youtube = address
        places.signIn = address.appending(path: "auth")
        places.token = address.appending(path: "token")
        let channels = Channels(places: places, youtube: YouTube(places: places), open: browser)
        try channels.enterClient(id: "a client for the tests", secret: "its secret")
        return channels
    }

    private func signIn(of channel: String) throws -> String? {
        try Places(home: home).keychain.read("youtube-\(channel)")
    }

    @Test func aSignInAddsOneChannel() async throws {
        let channels = try await channels()
        let picked = StandIn.Channel.first[0]
        #expect(try await channels.connect() == .new(picked.id))

        let channel = try #require(channels.list.first)
        #expect(channels.list.count == 1)
        #expect(channel.id == picked.id)
        #expect(channel.name == picked.name)
        #expect(channel.handle == picked.customURL)
        #expect(channel.status == .connected)
        #expect(try SmallPicture.read(#require(channels.picture(channel))) != nil)
        #expect(try signIn(of: picked.id) != nil)
        #expect(try await self.channels().list.map(\.id) == [picked.id])
    }

    @Test func anAnswerWithAForeignStateAddsNothing() async throws {
        let (pages, opened) = AsyncStream.makeStream(of: URL.self)
        let channels = try await channels { opened.yield($0) }
        let connecting = Task { try await channels.connect() }
        var iterator = pages.makeAsyncIterator()
        let page = try #require(await iterator.next())
        let query = URLComponents(url: page, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let back = try #require(query.first { $0.name == "redirect_uri" }?.value)

        let (_, response) = try await URLSession.shared.data(from: #require(URL(string: "\(back)/?state=foreign&code=foreign")))
        #expect((response as? HTTPURLResponse)?.statusCode == 400)
        #expect(channels.isConnecting)
        channels.cancelConnecting()
        await #expect(throws: CancellationError.self) { try await connecting.value }
        #expect(channels.list.isEmpty)
        #expect(!google.requests.contains { $0.path == "/token" })
    }

    @Test func aRefusalAndAnAccountWithoutAChannelAddNothing() async throws {
        let channels = try await channels()
        google.behavior.denies = true
        await #expect { try await channels.connect() } throws: { if case ConnectProblem.denied = $0 { true } else { false } }
        google.behavior.denies = false
        google.behavior.picks = nil
        await #expect { try await channels.connect() } throws: { if case ConnectProblem.noChannel = $0 { true } else { false } }
        #expect(channels.list.isEmpty)
    }

    @Test func aKnownChannelIsRenewedAndARemovedOneComesBack() async throws {
        let channels = try await channels()
        let id = StandIn.Channel.first[0].id
        _ = try await channels.connect()
        let first = try signIn(of: id)
        #expect(try await channels.connect() == .renewed(id))
        #expect(channels.list.count == 1)
        #expect(try signIn(of: id) != first)

        try channels.update(id) { $0.status = .removed }
        #expect(try await channels.connect() == .back(id))
        #expect(channels.list.map(\.status) == [.connected])
    }

    @Test func pickingAnotherChannelLeavesTheFirstAsItWas() async throws {
        let channels = try await channels()
        let picked = StandIn.Channel.first.map(\.id)
        _ = try await channels.connect()
        try channels.update(picked[0]) { $0.status = .needsSignIn }

        google.behavior.picks = picked[1]
        #expect(try await channels.connect() == .new(picked[1]))
        #expect(channels.list.map(\.id) == Array(picked[..<2]))
        #expect(channels.list.map(\.status) == [.needsSignIn, .connected])
    }

    @Test func onlyARefusedRenewalMarksAChannel() async throws {
        let channels = try await channels()
        let id = StandIn.Channel.first[0].id
        // Every call has to renew the sign-in first, since what Google gives for it is taken as ended a minute early.
        google.behavior.tokenLife = 60
        _ = try await channels.connect()

        google.behavior.breaksOff = true
        await channels.readAgain()
        google.behavior.breaksOff = false
        google.behavior.failure = (500, "backendError")
        await channels.readAgain()
        google.behavior.failure = nil
        #expect(google.requests.count { $0.path == "/token" } == 3)
        #expect(channels.list.map(\.status) == [.connected])

        google.revoke(id)
        await channels.readAgain()
        let channel = try #require(channels.list.first)
        #expect(channel.status == .needsSignIn)
        #expect(channel.name == StandIn.Channel.first[0].name)
        #expect(channels.picture(channel) != nil)
    }

    @Test func aRemovedChannelLeavesItsRecordAndNoSignIn() async throws {
        let channels = try await channels()
        let id = StandIn.Channel.first[0].id
        _ = try await channels.connect()
        var before: ChannelStatus?
        channels.removing.append { before = channels.channel($0)?.status }

        try await channels.remove(id)
        #expect(before == .connected)
        #expect(try signIn(of: id) == nil)
        #expect(channels.present.isEmpty)
        let places = Places(home: home)
        let stored = Channels(places: places, youtube: YouTube(places: places)).list
        #expect(stored.map(\.name) == [StandIn.Channel.first[0].name])
        #expect(stored.map(\.status) == [.removed])
    }

    @Test func anotherClientEndsTheSignInsOfConnectedChannels() async throws {
        let channels = try await channels()
        let picked = StandIn.Channel.first.map(\.id)
        _ = try await channels.connect()
        google.behavior.picks = picked[1]
        _ = try await channels.connect()
        try await channels.remove(picked[1])

        try channels.enterClient(id: "another client", secret: "its secret")
        #expect(channels.list.map(\.status) == [.needsSignIn, .removed])
        #expect(try signIn(of: picked[0]) == nil)
    }
}
