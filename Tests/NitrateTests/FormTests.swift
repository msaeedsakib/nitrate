import Foundation
import Testing

@testable import Nitrate

@MainActor
final class FormTests {
    private let home = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    private lazy var library = Library(places: Places(home: home))

    deinit {
        try? FileManager.default.removeItem(at: home)
    }

    private let last = FormValues(
        title: "Why kettles sing", description: "Steam and a small hole.", tags: ["kettle"], visibility: .unlisted,
        when: .at(Date(timeIntervalSinceReferenceDate: 900_000_000)), thumbnail: "files/Kettle.png",
        playlists: [Playlist(id: "PLmadeup", title: "Kitchen")], category: .id("27"), madeForKids: true,
        tellSubscribers: false, altered: true, paidPromotion: true, embedding: false, licence: .creativeCommon)

    @Test func whatWasNotSetFollowsTheLastUpload() {
        var form = Form()
        #expect(form.values(last: nil) == FormValues())
        // The same as it shows already, which still counts as set.
        form.visibility = .unlisted
        form.category = .leftToYouTube

        var expected = FormValues()
        expected.visibility = .unlisted
        expected.playlists = last.playlists
        expected.madeForKids = true
        expected.tellSubscribers = false
        expected.altered = true
        expected.paidPromotion = true
        expected.embedding = false
        expected.licence = .creativeCommon
        #expect(form.values(last: last) == expected)

        var changed = last
        changed.visibility = .private
        changed.category = .id("22")
        changed.madeForKids = false
        expected.madeForKids = false
        #expect(form.values(last: changed) == expected)
    }

    @Test func whatBelongsToOneVideoDoesNotComeFromTheLastUpload() {
        let values = Form().values(last: last)
        #expect(values.title == "")
        #expect(values.description == "")
        #expect(values.tags == [])
        #expect(values.thumbnail == nil)
        #expect(values.when == .now)
    }

    @Test func aFormIsTheSameAfterTheVideoWasInOther() throws {
        let kettle = Owner.channel("UCmadeup-kettle")
        let id = try library.create(NewVideo(name: "Steam", owner: kettle, kind: .short, shape: .vertical)).id
        try library.setForm(id) {
            $0.title = "Why kettles sing"
            $0.tags = ["kettle", "steam"]
            $0.when = .at(Date(timeIntervalSinceReferenceDate: 900_000_000.25))
            $0.category = .leftToYouTube
            $0.playlists = []
        }
        let form = library.video(id)?.form
        #expect(form?.title == "Why kettles sing")
        try library.move(id, to: .other)
        try library.move(id, to: kettle)
        #expect(library.video(id)?.form == form)
        #expect(Library(places: Places(home: home)).video(id)?.form == form)
    }

    @Test func playlistsStayWithTheirChannel() throws {
        let kettle = Channel(id: "UCmadeup-kettle", name: "The Quiet Kettle", handle: nil, picture: "")
        let tram = Channel(
            id: "UCmadeup-tram", name: "Tram Window Stories", handle: nil, picture: "",
            lastUpload: FormValues(playlists: [Playlist(id: "PLtram", title: "Trams")], madeForKids: true))
        let kitchen = [Playlist(id: "PLmadeup", title: "Kitchen")]
        func make() throws -> UUID {
            let video = NewVideo(name: "Steam", owner: .channel(kettle.id), kind: .short, shape: .vertical)
            let id = try library.create(video).id
            try library.setForm(id) {
                $0.title = "Why kettles sing"
                $0.category = .id("27")
                $0.choose(kitchen, of: kettle.id)
            }
            return id
        }

        for stops in [[Owner.channel(tram.id)], [.other, .channel(tram.id)]] {
            let id = try make()
            for stop in stops { try library.move(id, to: stop) }
            let values = library.video(id)?.formValues(on: tram)
            #expect(values?.playlists == [])
            #expect(values?.title == "Why kettles sing")
            #expect(values?.category == .id("27"))
            #expect(values?.madeForKids == true)
        }

        let id = try make()
        try library.move(id, to: .other)
        try library.move(id, to: .channel(kettle.id))
        #expect(library.video(id)?.formValues(on: kettle).playlists == kitchen)
    }

    @Test func tagsAreCountedAsYouTubeDoes() {
        #expect(FormValues.count(["vending machine", "chips", "how it works"]) == 38)
        #expect(FormValues.count([]) == 0)
    }

    @Test func whatIsLongerThanYouTubeTakesIsFound() {
        // Each of these emoji is one character of Unicode, but two units of a String in JavaScript and four bytes.
        var values = FormValues(
            title: String(repeating: "🫖", count: 100), description: String(repeating: "🫖", count: 5000),
            tags: [String(repeating: "a", count: 249), String(repeating: "🫖", count: 250)])
        #expect(values.problems(now: .now) == [])
        values.title += "a"
        values.description += "a"
        values.tags[0] += "a"
        #expect(values.problems(now: .now) == [.titleTooLong, .descriptionTooLong, .tagsTooLong])
    }

    @Test(arguments: ["<", ">"])
    func symbolsYouTubeDoesNotTakeAreFound(symbol: String) {
        let values = FormValues(title: "Hot \(symbol) cold", description: "Steam \(symbol) water")
        #expect(values.problems(now: .now) == [.titleSymbols, .descriptionSymbols])
    }

    @Test func aDateIsOnlyForAPublicVideo() {
        let date = Date.now.addingTimeInterval(3600)
        var last = last
        last.visibility = .private
        var form = Form(title: "Steam")
        form.when = .at(date)
        #expect(form.visibility == .public)
        #expect(form.values(last: last).visibility == .public)
        #expect(form.values(last: last).problems(now: .now) == [])
        #expect(form.values(last: last).problems(now: date) == [.datePassed])

        form.visibility = .unlisted
        #expect(form.when == .now)
        #expect(form.values(last: last).visibility == .unlisted)
    }

    @Test func aShortOfThreeMinutesIsStillAShort() {
        #expect(!Kind.short.isTooLong(180))
        #expect(Kind.short.isTooLong(180.02))
        #expect(!Kind.normal.isTooLong(600))
    }
}
