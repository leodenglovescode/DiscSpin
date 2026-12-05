import Foundation
import Yams

struct LyricWord: Sendable {
    let text: String
    let start: TimeInterval
    let end: TimeInterval
}

struct LyricLine: Identifiable, Sendable {
    let id: Int
    let time: TimeInterval
    let text: String
    var end: TimeInterval? = nil
    var words: [LyricWord] = []

    func activeWord(at position: TimeInterval) -> Int? {
        words.lastIndex { $0.start <= position && position < $0.end && !$0.text.allSatisfy(\.isWhitespace) }
    }
}

struct Lyrics: Decodable, Sendable {
    private struct Payload: Decodable {
        let instrumental: Bool?
        let plainLyrics: String?
        let syncedLyrics: String?
        let lyricsfile: String?
        let hasWordSync: Bool?
    }

    private struct SearchRecord: Decodable {
        let trackName: String?
        let artistName: String?
        let duration: Double?
        let payload: Payload

        private enum CodingKeys: String, CodingKey { case trackName, artistName, duration }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            trackName = try values.decodeIfPresent(String.self, forKey: .trackName)
            artistName = try values.decodeIfPresent(String.self, forKey: .artistName)
            duration = try values.decodeIfPresent(Double.self, forKey: .duration)
            payload = try Payload(from: decoder)
        }
    }

    let instrumental: Bool?
    let plainLyrics: String?
    let lines: [LyricLine]
    private let providerSupportsWordSync: Bool

    private var hasWordSync: Bool { lines.contains { !$0.words.isEmpty } }

    init(from decoder: Decoder) throws {
        self.init(payload: try Payload(from: decoder))
    }

    private init(payload: Payload) {
        providerSupportsWordSync = payload.hasWordSync != nil || payload.lyricsfile != nil
        let file = payload.lyricsfile.flatMap(LyricsFile.parse)
        instrumental = payload.instrumental ?? file?.metadata?.instrumental
        plainLyrics = payload.plainLyrics ?? file?.plain
        let lineSynced = Self.parseLRC(payload.syncedLyrics)
        let timedLines = file?.timedLines ?? []
        lines = lineSynced.isEmpty || timedLines.contains { !$0.words.isEmpty } ? timedLines : lineSynced
    }

    func activeLine(at position: TimeInterval) -> Int? {
        lines.lastIndex { $0.time <= position && position < ($0.end ?? .infinity) }
    }

    static func fetch(_ url: URL, server: String, track: String, artist: String,
                      duration: TimeInterval) async throws -> Lyrics? {
        guard let data = try await Service.fetch(url) else { return nil }
        let exact = try JSONDecoder().decode(Lyrics.self, from: data)
        guard exact.providerSupportsWordSync, exact.instrumental != true, !exact.hasWordSync,
              !exact.lines.isEmpty else { return exact }

        let search = try Service.url(server, path: ["api", "search"], query: [
            .init(name: "track_name", value: track), .init(name: "artist_name", value: artist)
        ])
        let matches = try? await Service.fetch(search)
        try Task.checkCancellation()
        return matches.flatMap { exact.wordSyncedAlternative(in: $0, track: track, artist: artist, duration: duration) }
            ?? exact
    }

    func wordSyncedAlternative(in data: Data, track: String, artist: String, duration: TimeInterval) -> Lyrics? {
        guard let records = try? JSONDecoder().decode([SearchRecord].self, from: data) else { return nil }
        let reference = Self.anchors(for: lines)
        guard !reference.isEmpty else { return nil }
        let titleKey = Self.normalized(track)
        let artistKey = Self.normalized(artist)
        let compatible = records.compactMap { record -> (SearchRecord, TimeInterval)? in
            guard record.payload.hasWordSync == true, record.payload.instrumental != true,
                  let length = record.duration, abs(length - duration) <= 2,
                  let title = record.trackName, Self.normalized(title) == titleKey,
                  let performer = record.artistName, Self.normalized(performer) == artistKey,
                  let score = Self.alignmentScore(reference, Self.parseLRC(record.payload.syncedLyrics))
            else { return nil }
            return (record, score)
        }
        for (record, _) in compatible.sorted(by: { $0.1 < $1.1 }) {
            let lyrics = Lyrics(payload: record.payload)
            if lyrics.hasWordSync { return lyrics }
        }
        return nil
    }

    private static func anchors(for lines: [LyricLine]) -> [String: [TimeInterval]] {
        var anchors: [String: [TimeInterval]] = [:]
        for line in lines {
            let key = normalized(line.text)
            if !key.isEmpty { anchors[key, default: []].append(line.time) }
        }
        return anchors
    }

    private static func alignmentScore(_ reference: [String: [TimeInterval]], _ candidate: [LyricLine]) -> TimeInterval? {
        let other = anchors(for: candidate)
        var gaps: [TimeInterval] = []
        for (text, times) in reference {
            guard let matches = other[text] else { continue }
            let distances = times.flatMap { time in matches.map { abs(time - $0) } }
            if let closest = distances.min() { gaps.append(closest) }
        }
        let required = max(min(3, reference.count), (reference.count + 2) / 3)
        guard gaps.count >= required else { return nil }
        let median = gaps.sorted()[gaps.count / 2]
        return median <= 2 ? median : nil
    }

    private static func normalized(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .filter { $0.isLetter || $0.isNumber }
    }

    private static func parseLRC(_ source: String?) -> [LyricLine] {
        guard let source else { return [] }
        var entries: [(Double, String)] = []
        for raw in source.split(whereSeparator: \.isNewline) {
            var line = raw[...]
            var times: [Double] = []
            while line.first == "[", let end = line.firstIndex(of: "]") {
                let time = line[line.index(after: line.startIndex)..<end].split(separator: ":")
                guard time.count == 2, let minutes = Double(time[0]), let seconds = Double(time[1]),
                      minutes.isFinite, seconds.isFinite, minutes >= 0, (0..<60).contains(seconds)
                else { break }
                times.append(minutes * 60 + seconds)
                line = line[line.index(after: end)...]
            }
            let text = line.trimmingCharacters(in: .whitespaces)
            entries.append(contentsOf: times.map { ($0, text) })
        }
        return entries.sorted { $0.0 < $1.0 }.enumerated().map {
            LyricLine(id: $0.offset, time: $0.element.0, text: $0.element.1)
        }
    }

    static func request(server: String, track: String, artist: String,
                        album: String, duration: TimeInterval) throws -> URL {
        try Service.url(server, path: ["api", "get"], query: [
            .init(name: "track_name", value: track), .init(name: "artist_name", value: artist),
            .init(name: "album_name", value: album), .init(name: "duration", value: String(Int(duration.rounded())))
        ])
    }
}

private struct LyricsFile: Decodable {
    struct Metadata: Decodable {
        let instrumental: Bool?
    }

    struct Line: Decodable {
        let text: String
        let startMs: Int
        let endMs: Int?
        let words: [Word]?

        enum CodingKeys: String, CodingKey {
            case text, words
            case startMs = "start_ms"
            case endMs = "end_ms"
        }

        struct Word: Decodable {
            let text: String
            let startMs: Int
            let endMs: Int?

            enum CodingKeys: String, CodingKey {
                case text
                case startMs = "start_ms"
                case endMs = "end_ms"
            }
        }

        func timedLine(id: Int, nextStartMs: Int?) -> LyricLine {
            let explicitEnd = endMs.flatMap { $0 >= startMs ? $0 : nil }
            let sourceWords = words ?? []
            let timedWords = sourceWords.enumerated().compactMap { index, word -> LyricWord? in
                guard word.startMs >= 0 else { return nil }
                let start = Double(word.startMs) / 1_000
                let next = sourceWords.dropFirst(index + 1).first?.startMs
                let end = word.endMs ?? next ?? explicitEnd
                let nextLine = nextStartMs.map { Double($0) / 1_000 } ?? .infinity
                let stop = end.map { Double($0) / 1_000 } ?? min(nextLine, start + 0.65)
                guard stop >= start else { return nil }
                return LyricWord(text: word.text, start: start, end: stop)
            }
            let displayWords = timedWords.count == sourceWords.count ? timedWords : []
            return LyricLine(id: id, time: Double(startMs) / 1_000,
                             text: displayWords.isEmpty ? text : displayWords.map(\.text).joined(),
                             end: explicitEnd.map { Double($0) / 1_000 }, words: displayWords)
        }
    }

    let version: String
    let metadata: Metadata?
    let plain: String?
    let lines: [Line]?

    var timedLines: [LyricLine] {
        let ordered = (lines ?? []).filter { $0.startMs >= 0 }.sorted { $0.startMs < $1.startMs }
        return ordered.enumerated().map { index, line in
            line.timedLine(id: index, nextStartMs: ordered.dropFirst(index + 1).first?.startMs)
        }
    }

    static func parse(_ source: String) -> Self? {
        guard source.utf8.count <= 512_000,
              let node = try? compose(yaml: source, Resolver.default.removing(.merge)),
              let file = try? YAMLDecoder().decode(Self.self, from: node), file.version == "1.0"
        else { return nil }
        return file
    }
}
