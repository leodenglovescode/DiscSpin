import Foundation
import Testing
@testable import DiscSpin

private func cacheEntry(_ key: PressingCache.Key, selected: String, cover: PressingCache.Cover? = nil) -> PressingCache.Entry {
    let albums = ["first", "second"].map {
        Album(id: $0, title: "Album", artist: "Artist", year: "1994",
              tracks: [CatalogTrack(title: "Song", artist: "Artist")], releaseGroup: nil,
              edition: nil, exactPressing: false)
    }
    return PressingCache.Entry(toc: key.toc, catalogServer: key.server, matches: albums,
                               selectedID: selected, cover: cover)
}

@Test func pressingAndCoverSurviveRestartAndFollowSelection() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }

    let key = PressingCache.Key(toc: "1 1 30000 150", server: "https://musicbrainz.org")
    let cover = PressingCache.Cover(server: "https://coverartarchive.org", data: Data([1, 2, 3]))
    let cache = PressingCache(directory: directory)
    try await cache.save(cacheEntry(key, selected: "second", cover: cover), for: key, limit: 8_000)
    let reopened = PressingCache(directory: directory)
    let remembered = try #require(await reopened.load(key))
    #expect(remembered.selectedID == "second")
    #expect(remembered.matches.count == 2)
    #expect(remembered.cover?.data == cover.data)
    let other = PressingCache.Key(toc: key.toc, server: "https://example.net")
    #expect(await reopened.load(other) == nil)

    try await reopened.save(cacheEntry(key, selected: "second"), for: key, limit: 8_000)
    #expect(await reopened.load(key)?.cover?.data == cover.data)
    try await reopened.save(cacheEntry(key, selected: "first"), for: key, limit: 8_000)
    let changed = try #require(await reopened.load(key))
    #expect(changed.selectedID == "first")
    #expect(changed.cover == nil)
}

@Test func trimmingDropsOldestEntryAndSkipsOversizedArtwork() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }

    let cache = PressingCache(directory: directory)
    let old = PressingCache.Key(toc: "1 1 30000 150", server: "https://musicbrainz.org")
    let recent = PressingCache.Key(toc: "1 1 40000 150", server: old.server)
    let huge = PressingCache.Key(toc: "1 1 50000 150", server: old.server)
    try await cache.save(cacheEntry(old, selected: "first"), for: old, limit: 8_000)
    try await cache.save(cacheEntry(recent, selected: "first"), for: recent, limit: 8_000)
    let recentFile = directory.appendingPathComponent(recent.filename)
    try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1)],
                                          ofItemAtPath: recentFile.path)
    let size = try #require(recentFile.resourceValues(forKeys: [.fileSizeKey]).fileSize)

    #expect(await cache.load(recent) != nil)
    let oldFile = directory.appendingPathComponent(old.filename)
    try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 2)],
                                          ofItemAtPath: oldFile.path)
    try await cache.trim(to: size)
    #expect(await cache.load(old) == nil)
    #expect(await cache.load(recent) != nil)

    let cover = PressingCache.Cover(server: "https://coverartarchive.org", data: Data(repeating: 1, count: size))
    try await cache.save(cacheEntry(huge, selected: "first", cover: cover), for: huge, limit: size)
    #expect(await cache.load(huge) == nil)
    #expect(await cache.load(recent) != nil)
}
