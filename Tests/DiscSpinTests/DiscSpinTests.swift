import Foundation
import Testing
@testable import DiscSpin

@Test func discIDUsesAudioSessionLeadOut() {
    func descriptor(session: UInt8, point: UInt8, frame: Int, control: UInt8 = 0) -> [UInt8] {
        [session, 0x10 | control, 0, point, 0, 0, 0, 0,
         UInt8(frame / 4500), UInt8((frame % 4500) / 75), UInt8(frame % 75)]
    }
    let tracks = descriptor(session: 1, point: 1, frame: 150)
        + descriptor(session: 1, point: 2, frame: 13_650)
        + descriptor(session: 1, point: 3, frame: 27_150)
    let audio = tracks + descriptor(session: 1, point: 0xA2, frame: 40_000)
    let data = descriptor(session: 2, point: 4, frame: 51_400, control: 4)
        + descriptor(session: 2, point: 0xA2, frame: 60_000)
    let toc = Data([0, UInt8(audio.count + data.count + 2), 1, 2] + audio + data)
    #expect(DiscTOC.read(toc, audioTracks: [1, 2, 3])?.id == "QtaxVAzg2L2fmybz.Ab.A1wfDW0-")
    #expect(DiscTOC.read(toc, audioTracks: [1, 2, 3])?.query == "1 3 40000 150 13650 27150")
    #expect(DiscTOC.read(toc, audioTracks: [1, 2, 3, 4]) == nil)
    #expect(DiscTOC.read(toc.dropLast(), audioTracks: [1, 2, 3]) == nil)
}

@Test func lyricRequestPreservesSymbolsAndCustomBasePath() throws {
    let url = try Lyrics.request(server: "https://example.com/lyrics/",
                                 track: "You + Me & Us", artist: "A/B", album: "夜", duration: 145.7)
    #expect(url.path == "/lyrics/api/get")
    let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
    #expect(components.percentEncodedQuery?.contains("You%20%2B%20Me%20%26%20Us") == true)
    #expect(components.queryItems?.first { $0.name == "duration" }?.value == "146")
}

@Test func syncedLyricsSortAndRetainBlankTimingMarkers() throws {
    let text = """
        [ar:An Artist]
        [00:04.10] [unused]
        [00:01.05][00:07.50] Hello
        [00:04.75]
        """
    let data = try JSONSerialization.data(withJSONObject: ["syncedLyrics": text])
    let lyrics = try JSONDecoder().decode(Lyrics.self, from: data)
    #expect(lyrics.lines.map(\.time) == [1.05, 4.10, 4.75, 7.5])
    #expect(lyrics.lines.map(\.text) == ["Hello", "[unused]", "", "Hello"])
}

@Test func ranksClosestPressingAndKeepsUserChoiceForApproximateMatches() throws {
    let disc = [
        DiscTrack(number: 1, file: URL(fileURLWithPath: "/track1"), title: "Sunrise", duration: 90),
        DiscTrack(number: 2, file: URL(fileURLWithPath: "/track2"), title: "Daylight", duration: 120)
    ]
    let data = Data("""
        {"releases":[
          {"id":"far","title":"A record","date":"1994","status":"Official",
           "media":[{"tracks":[{"title":"Sunrise","length":92000},{"title":"Daylight","length":122000}]}]},
          {"id":"wrong","title":"A record","date":"1994","status":"Official",
           "media":[{"tracks":[{"title":"Sunrise","length":90000},{"title":"Nightfall","length":120000}]}]},
          {"id":"closest","title":"A record","date":"1998","status":"Official",
           "media":[{"tracks":[{"title":"Sunrise","length":90040},{"title":"Daylight","length":120050}]}]}
        ]}
        """.utf8)
    let matches = try MusicBrainz.matches(from: data, discID: "new-id", tracks: disc, discTitle: "A record")
    #expect(matches.map(\.id) == ["closest", "far"])
    #expect(!PressingSelection.automatic.asksUser(about: matches))
    #expect(PressingSelection.ask.asksUser(about: matches))
    #expect(PressingSelection.ask.asksUser(about: Array(matches.prefix(1))))
}

@Test func exactDiscIDWinsAndSingleExactMatchNeedsNoPrompt() throws {
    let track = DiscTrack(number: 1, file: URL(fileURLWithPath: "/track1"), title: "Track 1", duration: 90)
    let data = Data("""
        {"id":"known-id","releases":[
          {"id":"exact","title":"CD","media":[{"discs":[{"id":"known-id"}],"tracks":[{"title":"Song"}]}]},
          {"id":"other","title":"CD","media":[{"discs":[{"id":"another-id"}],"tracks":[{"title":"Song","length":90000}]}]}
        ]}
        """.utf8)
    let matches = try MusicBrainz.matches(from: data, discID: "known-id", tracks: [track], discTitle: "CD")
    #expect(matches.map(\.id) == ["exact"])
    #expect(!PressingSelection.ask.asksUser(about: matches))
}

@Test func sharedDiscIDPrefersStandaloneAndKeepsOtherEditionsSearchable() throws {
    let track = DiscTrack(number: 1, file: URL(fileURLWithPath: "/track1"), title: "Track 1", duration: 90)
    let data = Data("""
        {"id":"shared","releases":[
          {"id":"box","title":"Collected Records","date":"2010","status":"Official","cover-art-archive":{"front":true},
           "media":[{"position":1,"tracks":[]},{"position":2,"discs":[{"id":"shared"}],"tracks":[{"title":"Song"}]}]},
          {"id":"standalone","title":"One Record","date":"2013","label-info":[{"label":{"name":"Small Label"},"catalog-number":"SL 001"}],
           "barcode":"222222","media":[{"position":1,"discs":[{"id":"shared"}],"tracks":[{"title":"Song"}]}]}
        ]}
        """.utf8)
    let matches = try MusicBrainz.matches(from: data, discID: "shared", tracks: [track], discTitle: "Audio CD")
    #expect(matches.map(\.id) == ["standalone", "box"])
    #expect(matches.map(\.exactPressing) == [true, true])
    #expect(matches.filter { $0.matchesPressingFilter("small 222222") }.map(\.id) == ["standalone"])
    let namedBox = try MusicBrainz.matches(from: data, discID: "shared", tracks: [track], discTitle: "Collected Records")
    #expect(namedBox.first?.id == "box")

    var cache = PressingCache.Entry(toc: "toc", catalogServer: "server", matches: Array(matches.reversed()),
                                   selectedID: "box", cover: nil)
    #expect(cache.preferredMatches.first?.id == "standalone")
    cache.explicitlySelected = true
    #expect(cache.preferredMatches.first?.id == "box")
}

@Test func manualReleaseLookupSelectsTheMatchingMedium() throws {
    let track = DiscTrack(number: 1, file: URL(fileURLWithPath: "/track1"), title: "Track 1", duration: 90)
    let id = "65d83a1c-82d3-43a6-8c35-1b9de0f410b1"
    #expect(MusicBrainz.releaseID(from: " https://musicbrainz.org/release/\(id)?x=1 ") == id)
    #expect(MusicBrainz.releaseID(from: "https://musicbrainz.org/recording/\(id)") == nil)
    let data = Data("""
        {"id":"\(id)","title":"Two Discs","media":[
          {"position":1,"tracks":[{"title":"Other song","length":84000}]},
          {"position":2,"discs":[{"id":"shared"}],"tracks":[{"title":"Correct song","length":90000}]}
        ]}
        """.utf8)
    let match = try MusicBrainz.manualMatch(from: data, discID: "shared", tracks: [track])
    #expect(match?.tracks.first?.title == "Correct song")
    #expect(match?.edition == "Disc 2 of 2")
    #expect(match?.exactPressing == true)
    let fallback = try MusicBrainz.manualMatch(from: data, discID: nil, tracks: [track])
    #expect(fallback?.exactPressing == false)
}
