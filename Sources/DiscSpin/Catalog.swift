import Foundation

enum CatalogProvider: String, CaseIterable, Identifiable {
    case musicBrainz = "MusicBrainz"
    case custom = "Custom MusicBrainz server"
    case off = "Off"
    var id: Self { self }
}

enum ServiceDefaults {
    static let musicBrainz = "https://musicbrainz.org"
    static let artwork = "https://coverartarchive.org"
    static let lyrics = "https://lrclib.net"
    static let userAgent = "DiscSpin/0.1 (macOS optical audio player)"
}

enum ServiceError: LocalizedError {
    case invalidServer, status(Int)
    var errorDescription: String? {
        switch self {
        case .invalidServer: "Enter a valid HTTP or HTTPS server URL in Settings."
        case .status(let code): "The server returned HTTP \(code)."
        }
    }
}

struct Service {
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()

    static func url(_ base: String, path: [String], query: [URLQueryItem] = []) throws -> URL {
        let value = base.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var components = URLComponents(string: value),
              ["http", "https"].contains(components.scheme?.lowercased() ?? ""),
              let host = components.host, !host.isEmpty, components.user == nil,
              components.password == nil, components.query == nil, components.fragment == nil
        else { throw ServiceError.invalidServer }
        let basePath = components.path.hasSuffix("/") ? String(components.path.dropLast()) : components.path
        components.path = basePath + (path.isEmpty ? "" : "/" + path.joined(separator: "/"))
        components.queryItems = query.isEmpty ? nil : query
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = components.url else { throw ServiceError.invalidServer }
        return url
    }

    static func fetch(_ url: URL, accept: String = "application/json") async throws -> Data? {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue(ServiceDefaults.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(accept, forHTTPHeaderField: "Accept")
        let (data, response): (Data, URLResponse)
        if #available(macOS 12.0, *) {
            (data, response) = try await session.data(for: request)
        } else {
            (data, response) = try await fetchLegacy(request)
        }
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        if response.statusCode == 404 { return nil }
        guard (200..<300).contains(response.statusCode) else { throw ServiceError.status(response.statusCode) }
        return data
    }

    private static func fetchLegacy(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let pending = LegacyRequest()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let task = session.dataTask(with: request) { data, response, error in
                    if let error { continuation.resume(throwing: error) }
                    else if let data, let response { continuation.resume(returning: (data, response)) }
                    else { continuation.resume(throwing: URLError(.badServerResponse)) }
                }
                pending.start(task)
            }
        } onCancel: {
            pending.cancel()
        }
    }
}

private final class LegacyRequest: @unchecked Sendable {
    private let lock = NSLock()
    private var task: URLSessionDataTask?
    private var cancelled = false

    func start(_ task: URLSessionDataTask) {
        lock.lock()
        defer { lock.unlock() }
        if cancelled { task.cancel() }
        else {
            self.task = task
            task.resume()
        }
    }

    func cancel() {
        lock.lock()
        defer { lock.unlock() }
        cancelled = true
        task?.cancel()
        task = nil
    }
}

struct CatalogTrack: Codable, Sendable {
    let title: String
    let artist: String?
}

struct Album: Codable, Sendable {
    let id: String
    let title: String
    let artist: String?
    let year: String?
    let tracks: [CatalogTrack]
    let releaseGroup: String?
    let edition: String?
    let exactPressing: Bool
    var mediaCount: Int? = nil

    var isMultiDisc: Bool {
        if let mediaCount { return mediaCount > 1 }
        return edition?.range(of: #"Disc [0-9]+$"#, options: .regularExpression) != nil
    }

    func matchesPressingFilter(_ query: String) -> Bool {
        let fields = [title, artist, edition, id].compactMap { $0 }.joined(separator: " ")
        return query.split(whereSeparator: \.isWhitespace).allSatisfy {
            fields.range(of: String($0), options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }
}

actor MusicBrainz {
    private struct Response: Decodable {
        let id: String?
        let releases: [Release]?
    }

    private struct Credit: Decodable {
        struct Artist: Decodable { let name: String }
        let name: String?
        let artist: Artist
        let joinphrase: String?
    }

    private struct Release: Decodable {
        struct LabelInfo: Decodable {
            struct Label: Decodable { let name: String }
            let label: Label?
            let catalogNumber: String?
            enum CodingKeys: String, CodingKey { case label, catalogNumber = "catalog-number" }
        }
        struct Identifier: Decodable { let id: String }
        struct ReleaseGroup: Decodable {
            let id: String
            let firstReleaseDate: String?
            enum CodingKeys: String, CodingKey { case id, firstReleaseDate = "first-release-date" }
        }
        struct Cover: Decodable { let front: Bool? }
        struct Medium: Decodable {
            struct Track: Decodable {
                struct Recording: Decodable {
                    let artistCredit: [Credit]?
                    enum CodingKeys: String, CodingKey { case artistCredit = "artist-credit" }
                }
                let title: String
                let length: Int?
                let artistCredit: [Credit]?
                let recording: Recording?
                enum CodingKeys: String, CodingKey {
                    case title, length, recording
                    case artistCredit = "artist-credit"
                }
            }

            let position: Int?
            let tracks: [Track]?
            let discs: [Identifier]?
        }

        let id: String
        let title: String
        let date: String?
        let country: String?
        let status: String?
        let barcode: String?
        let disambiguation: String?
        let labelInfo: [LabelInfo]?
        let artistCredit: [Credit]?
        let media: [Medium]?
        let releaseGroup: ReleaseGroup?
        let coverArtArchive: Cover?

        enum CodingKeys: String, CodingKey {
            case id, title, date, country, status, barcode, disambiguation, media
            case labelInfo = "label-info"
            case artistCredit = "artist-credit", releaseGroup = "release-group"
            case coverArtArchive = "cover-art-archive"
        }
    }

    private var nextRequest: UInt64 = 0
    func releases(server: String, toc: DiscTOC, tracks: [DiscTrack], discTitle: String) async throws -> [Album] {
        let request = try Service.url(server, path: ["ws", "2", "discid", toc.id], query: [
            .init(name: "fmt", value: "json"),
            .init(name: "cdstubs", value: "no"),
            .init(name: "inc", value: "recordings artist-credits release-groups labels"),
            .init(name: "toc", value: toc.query)
        ])
        let data: Data?
        do {
            data = try await fetch(request)
        } catch ServiceError.status(let code) where code == 429 || code == 503 {
            try await Task.sleep(nanoseconds: 3_000_000_000)
            data = try await fetch(request)
        }
        guard let data else { return [] }
        return try Self.matches(from: data, discID: toc.id, tracks: tracks, discTitle: discTitle)
    }

    static func releaseID(from input: String) -> String? {
        let input = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if let id = UUID(uuidString: input) { return id.uuidString.lowercased() }
        guard let url = URL(string: input), ["https", "http"].contains(url.scheme ?? ""),
              let release = url.pathComponents.firstIndex(of: "release"),
              url.pathComponents.indices.contains(release + 1),
              let id = UUID(uuidString: url.pathComponents[release + 1]) else { return nil }
        return id.uuidString.lowercased()
    }

    func pressing(server: String, releaseID: String, discID: String?, tracks: [DiscTrack]) async throws -> Album? {
        let url = try Service.url(server, path: ["ws", "2", "release", releaseID], query: [
            .init(name: "fmt", value: "json"),
            .init(name: "inc", value: "recordings artist-credits release-groups labels discids")
        ])
        guard let data = try await fetch(url) else { return nil }
        return try Self.manualMatch(from: data, discID: discID, tracks: tracks)
    }

    static func manualMatch(from data: Data, discID: String?, tracks: [DiscTrack]) throws -> Album? {
        let release = try JSONDecoder().decode(Release.self, from: data)
        let candidates = (release.media ?? []).filter { $0.tracks?.count == tracks.count }
        guard !tracks.isEmpty else { return nil }
        if let discID, let exact = candidates.first(where: { $0.discs?.contains { $0.id == discID } == true }) {
            return album(for: release, medium: exact, exact: true)
        }
        let closest = candidates.compactMap { medium -> (Release.Medium, Double)? in
            guard let entries = medium.tracks, let score = distance(entries, from: tracks) else { return nil }
            return (medium, score)
        }.sorted { $0.1 < $1.1 }
        guard let best = closest.first, closest.count == 1 || closest[1].1 > best.1 else { return nil }
        return album(for: release, medium: best.0, exact: false)
    }

    private func fetch(_ url: URL) async throws -> Data? {
        let now = DispatchTime.now().uptimeNanoseconds
        let slot = max(now, nextRequest)
        nextRequest = slot + 1_000_000_000
        if slot > now { try await Task.sleep(nanoseconds: slot - now) }
        return try await Service.fetch(url)
    }

    static func matches(from data: Data, discID: String, tracks: [DiscTrack],
                        discTitle: String) throws -> [Album] {
        let response = try JSONDecoder().decode(Response.self, from: data)
        let title = normalized(discTitle)
        let ranked = (response.releases ?? []).compactMap { release
            -> (album: Album, distance: Double, titleMatch: Bool, quality: Int, date: String)? in
            let media = (release.media ?? []).filter { $0.tracks?.count == tracks.count }
            let exact = media.first { $0.discs?.contains { $0.id == discID } == true }
                ?? (response.id == discID && media.count == 1 && media[0].discs == nil ? media[0] : nil)
            let nearby = response.id == discID ? [] : media.compactMap { medium
                -> (medium: Release.Medium, distance: Double)? in
                guard let entries = medium.tracks, let distance = distance(entries, from: tracks) else { return nil }
                return (medium, distance)
            }
            let closest = nearby.min { $0.distance < $1.distance }
            guard let medium = exact ?? closest?.medium else { return nil }

            let album = album(for: release, medium: medium, exact: exact != nil)
            let quality = (release.status == "Official" ? 2 : 0) + (release.coverArtArchive?.front == true ? 1 : 0)
            let sameTitle = normalized(release.title) == title
            let date = release.date.flatMap { $0.isEmpty ? nil : $0 } ?? album.year ?? "9999"
            return (album, closest?.distance ?? 0, sameTitle, quality, date)
        }
        return ranked.sorted {
            if $0.album.exactPressing != $1.album.exactPressing { return $0.album.exactPressing }
            if $0.titleMatch != $1.titleMatch { return $0.titleMatch }
            if $0.album.exactPressing, $0.album.isMultiDisc != $1.album.isMultiDisc { return !$0.album.isMultiDisc }
            if !$0.album.exactPressing {
                if $0.distance != $1.distance { return $0.distance < $1.distance }
            }
            if $0.quality != $1.quality { return $0.quality > $1.quality }
            if $0.date != $1.date { return $0.date < $1.date }
            return $0.album.id < $1.album.id
        }.map(\.album)
    }

    private static func album(for release: Release, medium: Release.Medium, exact: Bool) -> Album {
        let artist = credit(release.artistCredit)
        var editionParts = [release.date, release.country, release.disambiguation]
        for label in release.labelInfo ?? [] {
            editionParts.append(contentsOf: [label.label?.name, label.catalogNumber])
        }
        editionParts.append(release.barcode)
        let mediaCount = release.media?.count ?? 0
        if mediaCount > 1 {
            editionParts.append(medium.position.map { "Disc \($0) of \(mediaCount)" })
        }
        let edition = editionParts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        let date = [release.date, release.releaseGroup?.firstReleaseDate].compactMap { $0 }
            .first { $0.prefix(4).count == 4 && $0.prefix(4).allSatisfy(\.isNumber) }
        return Album(id: release.id, title: release.title, artist: artist, year: date.map { String($0.prefix(4)) },
                          tracks: (medium.tracks ?? []).map {
                              CatalogTrack(title: $0.title,
                                           artist: credit($0.artistCredit ?? $0.recording?.artistCredit) ?? artist)
                          },
                          releaseGroup: release.releaseGroup?.id, edition: edition.isEmpty ? nil : edition,
                          exactPressing: exact, mediaCount: mediaCount)
    }

    private static func distance(_ candidate: [Release.Medium.Track], from disc: [DiscTrack]) -> Double? {
        let named = zip(candidate, disc).filter { $0.1.title != "Track \($0.1.number)" }
        if !named.allSatisfy({ normalized($0.0.title) == normalized($0.1.title) }) { return nil }
        let durations = zip(candidate, disc).compactMap { candidate, track in
            candidate.length.map { abs(Double($0) / 1000 - track.duration) }
        }
        let fullyNamed = named.count == disc.count && disc.count >= 2
        guard !disc.isEmpty, fullyNamed || durations.count == disc.count,
              durations.allSatisfy({ $0 <= (fullyNamed ? 5 : 2) }) else { return nil }
        let missing = Double(disc.count - durations.count) * 5
        return (durations.reduce(0, +) + missing) / Double(disc.count)
    }

    private static func normalized(_ title: String) -> String {
        String(title.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }

    private static func credit(_ credits: [Credit]?) -> String? {
        guard let credits, !credits.isEmpty else { return nil }
        return credits.map { ($0.name ?? $0.artist.name) + ($0.joinphrase ?? "") }.joined()
    }
}
