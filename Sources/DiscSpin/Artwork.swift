import Foundation
import ImageIO

actor ArtworkStore {
    static func publicCoverURL(_ url: URL) -> URL? {
        guard url.scheme == "https", url.host == "coverartarchive.org", url.user == nil,
              url.password == nil, url.port == nil, url.query == nil, url.fragment == nil else { return nil }
        return url
    }

    func cover(server: String, album: Album, alternatives: [String]) async throws -> PressingCache.Cover? {
        let paths = [["release", album.id]]
            + (album.releaseGroup.map { [["release-group", $0]] } ?? [])
            + alternatives.prefix(3).map { ["release", $0] }
        let sources = try paths.map { try Service.url(server, path: $0 + ["front-500"]) }
        let cover: PressingCache.Cover? = await withTaskGroup(of: PressingCache.Cover?.self) { group in
            for (index, url) in sources.enumerated() {
                group.addTask {
                    do {
                        if index > 0 { try await Task.sleep(nanoseconds: 300_000_000 * UInt64(index)) }
                        guard let data = try await Service.fetch(url, accept: "image/*"), Self.isImage(data)
                        else { return nil }
                        return PressingCache.Cover(server: server, data: data, publicURL: Self.publicCoverURL(url))
                    } catch { return nil }
                }
            }
            for await cover in group {
                if let cover {
                    group.cancelAll()
                    return cover
                }
            }
            return nil
        }
        try Task.checkCancellation()
        return cover
    }

    private static func isImage(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return false }
        return CGImageSourceGetCount(source) > 0 && CGImageSourceGetStatus(source) == .statusComplete
    }
}
