import CryptoKit
import Foundation

actor PressingCache {
    struct Key: Sendable {
        let toc: String
        let server: String

        private var digest: SHA256.Digest {
            SHA256.hash(data: Data("\(server)\n\(toc)".utf8))
        }

        var filename: String {
            digest.map { String(format: "%02x", $0) }.joined() + ".json"
        }
    }

    struct Cover: Codable, Sendable {
        let server: String
        let data: Data
        let publicURL: URL?

        init(server: String, data: Data, publicURL: URL? = nil) {
            self.server = server
            self.data = data
            self.publicURL = publicURL
        }
    }

    struct Entry: Codable, Sendable {
        let toc: String
        let catalogServer: String
        let matches: [Album]
        let selectedID: String
        let cover: Cover?
        var explicitlySelected: Bool? = nil

        var preferredMatches: [Album] {
            guard explicitlySelected == nil,
                  let selected = matches.first(where: { $0.id == selectedID }), selected.isMultiDisc,
                  let standalone = matches.first(where: { $0.exactPressing && !$0.isMultiDisc }) else { return matches }
            return [standalone] + matches.filter { $0.id != standalone.id }
        }
    }

    private let directory: URL

    init(directory: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
         .appendingPathComponent("DiscSpin/Pressings", isDirectory: true)) {
        self.directory = directory
    }

    func load(_ key: Key) -> Entry? {
        guard !Task.isCancelled, let entry = read(key) else { return nil }
        let file = directory.appendingPathComponent(key.filename)
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
        return entry
    }

    private func read(_ key: Key) -> Entry? {
        let file = directory.appendingPathComponent(key.filename)
        guard let data = try? Data(contentsOf: file),
              let entry = try? JSONDecoder().decode(Entry.self, from: data),
              entry.toc == key.toc, entry.catalogServer == key.server,
              entry.matches.contains(where: { $0.id == entry.selectedID }) else { return nil }
        return entry
    }

    func save(_ entry: Entry, for key: Key, limit: Int) throws {
        try Task.checkCancellation()
        let old = entry.cover == nil ? read(key) : nil
        let saved = Entry(toc: entry.toc, catalogServer: entry.catalogServer, matches: entry.matches,
                          selectedID: entry.selectedID,
                          cover: entry.cover ?? (old?.selectedID == entry.selectedID ? old?.cover : nil),
                          explicitlySelected: entry.explicitlySelected)
        let data = try JSONEncoder().encode(saved)
        guard data.count <= limit else {
            try trim(to: limit)
            return
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent(key.filename)
        try data.write(to: file, options: .atomic)
        try trim(to: limit, keeping: file)
    }

    func trim(to limit: Int) throws {
        try Task.checkCancellation()
        try trim(to: limit, keeping: nil)
    }

    private func trim(to limit: Int, keeping preserved: URL?) throws {
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys))
        var entries = files.compactMap { file -> (url: URL, bytes: Int, used: Date)? in
            guard file.pathExtension == "json", let info = try? file.resourceValues(forKeys: keys),
                  info.isRegularFile == true, let bytes = info.fileSize else { return nil }
            return (file, bytes, info.contentModificationDate ?? .distantPast)
        }
        var size = entries.reduce(0) { $0 + $1.bytes }
        guard size > limit else { return }
        entries.sort {
            if $0.used != $1.used { return $0.used < $1.used }
            return $0.url.lastPathComponent < $1.url.lastPathComponent
        }
        for entry in entries where entry.url != preserved {
            guard size > limit else { break }
            try FileManager.default.removeItem(at: entry.url)
            size -= entry.bytes
        }
    }
}
