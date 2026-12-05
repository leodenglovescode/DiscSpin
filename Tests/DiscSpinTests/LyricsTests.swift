import Foundation
import Testing
@testable import DiscSpin

@Test func lrclibWordTimingPreservesSpacingAndStopsAtGaps() throws {
    let document = """
    version: '1.0'
    lines:
      - text: 'A brighter sky'
        start_ms: 1000
        end_ms: 2800
        words:
          - {text: 'A ', start_ms: 1000, end_ms: 1200}
          - {text: 'brighter ', start_ms: 1500}
          - {text: sky, start_ms: 2100}
      - text: '灯が揺れる'
        start_ms: 3200
        words:
          - {text: '灯が', start_ms: 3200}
          - {text: '揺れる', start_ms: 3600}
      - {text: 'Line timing only', start_ms: 5300}
    """
    let lyrics = try decodeLyrics(lyricsfile: document, lrc: "[00:01.00] A brighter sky")
    #expect(lyrics.lines.map(\.text) == ["A brighter sky", "灯が揺れる", "Line timing only"])
    let line = try #require(lyrics.lines.first)
    #expect(line.words.map(\.text) == ["A ", "brighter ", "sky"])
    #expect(line.activeWord(at: 1.05) == 0)
    #expect(line.activeWord(at: 1.2) == nil)
    #expect(line.activeWord(at: 1.8) == 1)
    #expect(line.activeWord(at: 2.1) == 2)
    #expect(line.activeWord(at: 2.8) == nil)
    #expect(lyrics.activeLine(at: 2.9) == nil)
    #expect(lyrics.activeLine(at: 4) == 1)
    #expect(lyrics.lines[1].activeWord(at: 4.4) == nil)
    #expect(lyrics.lines[2].words.isEmpty)
}

@Test func invalidOrUnsupportedLyricsfileFallsBackToLineTiming() throws {
    for document in ["version: '2.0'", "version: [broken", "version: '1.0'\nlines: &a [*a]"] {
        let lyrics = try decodeLyrics(lyricsfile: document, lrc: "[00:02.00] Fallback")
        #expect(lyrics.lines.count == 1)
        #expect(lyrics.lines.first?.text == "Fallback")
        #expect(lyrics.lines.first?.words.isEmpty == true)
    }
}

@Test func lyricsfilePlainTextStaysUnsynced() throws {
    let lyrics = try decodeLyrics(lyricsfile: """
    version: "1.0"
    plain: |-
      First line
      Second line
    """)
    #expect(lyrics.lines.isEmpty)
    #expect(lyrics.plainLyrics == "First line\nSecond line")
}

private func decodeLyrics(lyricsfile: String, lrc: String? = nil) throws -> Lyrics {
    var payload = ["lyricsfile": lyricsfile]
    payload["syncedLyrics"] = lrc
    let data = try JSONSerialization.data(withJSONObject: payload)
    return try JSONDecoder().decode(Lyrics.self, from: data)
}

@Test func alternateEditionNeedsMatchingRecordingAndTiming() throws {
    let exact = try decodeLyrics(lyricsfile: "", lrc: """
    [00:01.00] Across the water
    [00:05.00] Follow the light
    [00:08.00] The sky clears
    """)
    let aligned = """
    [00:01.25] Across the water
    [00:05.10] Follow the light
    [00:08.25] The sky clears
    """
    let late = """
    [00:13.25] Across the water
    [00:17.10] Follow the light
    [00:20.25] The sky clears
    """
    let yaml = """
    version: '1.0'
    lines:
      - text: 'Across the water'
        start_ms: 1250
        words:
          - {text: 'Across ', start_ms: 1250}
          - {text: 'the ', start_ms: 1400}
          - {text: 'water', start_ms: 1575, end_ms: 1980}
      - {text: 'Follow the light', start_ms: 5100}
      - {text: 'The sky clears', start_ms: 8250}
    """
    func entry(title: String = "First Light", artist: String = "Demo Artist",
               duration: Int = 159, lrc: String) -> [String: Any] {
        ["trackName": title, "artistName": artist, "duration": duration,
         "hasWordSync": true, "syncedLyrics": lrc, "lyricsfile": yaml]
    }
    let incompatible = [entry(title: "First Light (Live)", lrc: aligned),
                        entry(artist: "Different Artist", lrc: aligned),
                        entry(duration: 180, lrc: aligned), entry(lrc: late)]
    let wrong = try JSONSerialization.data(withJSONObject: incompatible)
    #expect(exact.wordSyncedAlternative(in: wrong, track: "First Light", artist: "Demo Artist", duration: 159) == nil)

    let search = try JSONSerialization.data(withJSONObject: incompatible + [entry(lrc: aligned)])
    let result = try #require(exact.wordSyncedAlternative(in: search, track: "First Light", artist: "Demo Artist", duration: 159))
    #expect(result.lines.first?.activeWord(at: 1.65) == 2)
}
