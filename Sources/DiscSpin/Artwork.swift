import Foundation
import ImageIO

actor ArtworkStore {
    func cover(server: String, album: Album, alternatives: [String]) async throws -> Data? {
        let paths = [["release", album.id]]
            + (album.releaseGroup.map { [["release-group", $0]] } ?? [])
            + alternatives.prefix(3).map { ["release", $0] }
        let sources = try paths.map { try Service.url(server, path: $0 + ["front-500"]) }
        let data: Data? = await withTaskGroup(of: Data?.self) { group in
            for (index, url) in sources.enumerated() {
                group.addTask {
                    do {
                        if index > 0 { try await Task.sleep(nanoseconds: 300_000_000 * UInt64(index)) }
                        guard let data = try await Service.fetch(url, accept: "image/*"), Self.isImage(data)
                        else { return nil }
                        return data
                    } catch { return nil }
                }
            }
            for await data in group {
                if let data {
                    group.cancelAll()
                    return data
                }
            }
            return nil
        }
        try Task.checkCancellation()
        return data
    }

    private static func isImage(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return false }
        return CGImageSourceGetCount(source) > 0 && CGImageSourceGetStatus(source) == .statusComplete
    }
}
