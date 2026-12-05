import AVFoundation
import CryptoKit
import Darwin
import Foundation
import IOKit

enum AudioCDFormat {
    static let sampleRate = 44_100
    static let bitDepth = 16
    static let channels = 2
    static let bytesPerSecond = sampleRate * channels * bitDepth / 8
}

struct DiscTrack: Identifiable, Sendable {
    let number: Int
    let file: URL
    let title: String
    let duration: TimeInterval
    var id: Int { number }
}

struct AudioDisc: Sendable {
    let mount: URL
    let title: String
    let tracks: [DiscTrack]
    let toc: DiscTOC?
    var discID: String? { toc?.id }
}

struct CDMount: Hashable, Sendable {
    let device: String
    let url: URL

    static func current() -> [Self] {
        var filesystems: UnsafeMutablePointer<statfs>?
        let count = getmntinfo(&filesystems, MNT_NOWAIT)
        guard let filesystems, count > 0 else { return [] }
        return UnsafeBufferPointer(start: filesystems, count: Int(count)).compactMap { entry in
            guard string(entry.f_fstypename) == "cddafs" else { return nil }
            return Self(device: string(entry.f_mntfromname),
                        url: URL(fileURLWithPath: string(entry.f_mntonname), isDirectory: true))
        }
    }

    private static func string<T>(_ field: T) -> String {
        withUnsafeBytes(of: field) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
    }

    func readDisc() throws -> AudioDisc {
        let files = try FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        )
        let tracks = files.compactMap { file -> DiscTrack? in
            guard ["aiff", "aif", "aifc"].contains(file.pathExtension.lowercased()) else { return nil }
            let name = file.deletingPathExtension().lastPathComponent
            let digits = name.prefix { $0.isASCII && $0.isNumber }
            guard let number = Int(digits), (1...99).contains(number) else { return nil }
            let label = name.dropFirst(digits.count).trimmingCharacters(in: .whitespacesAndNewlines)
            let bytes = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            // cddafs synthesizes a small AIFF header ahead of stereo 16-bit CD samples.
            let duration = Double(max(0, bytes - 54)) / Double(AudioCDFormat.bytesPerSecond)
            let title = label.isEmpty || label == "Audio Track" ? "Track \(number)" : label
            return DiscTrack(number: number, file: file, title: title, duration: duration)
        }.sorted { $0.number < $1.number }

        guard !tracks.isEmpty else { throw DiscError.noTracks }
        return AudioDisc(mount: url, title: url.lastPathComponent, tracks: tracks,
                         toc: readTOC(trackNumbers: tracks.map(\.number)))
    }

    private func readTOC(trackNumbers: [Int]) -> DiscTOC? {
        let name = URL(fileURLWithPath: device).lastPathComponent
        let bsdName = name.hasPrefix("rdisk") ? String(name.dropFirst()) : name
        let service = IOServiceGetMatchingService(0, IOBSDNameMatching(0, 0, bsdName))
        if service != 0 {
            defer { IOObjectRelease(service) }
            let options = IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)
            let direct = IORegistryEntryCreateCFProperty(service, "TOC" as CFString, kCFAllocatorDefault, 0)
            let inherited = direct == nil
                ? IORegistryEntrySearchCFProperty(service, kIOServicePlane, "TOC" as CFString,
                                                   kCFAllocatorDefault, options)
                : nil
            if let data = (direct?.takeRetainedValue() ?? inherited) as? Data,
               let toc = DiscTOC.read(data, audioTracks: trackNumbers) {
                return toc
            }
        }
        return nil
    }
}

enum DiscError: LocalizedError {
    case noTracks, emptyTrack
    var errorDescription: String? {
        switch self {
        case .noTracks: "No audio tracks could be read from this disc."
        case .emptyTrack: "This track contains no playable audio."
        }
    }
}

struct DiscTOC: Sendable {
    let id: String
    let query: String

    static func read(_ data: Data, audioTracks: [Int]) -> DiscTOC? {
        let bytes = [UInt8](data)
        guard bytes.count >= 4, let first = audioTracks.first, let last = audioTracks.last,
              (1...99).contains(first), (first...99).contains(last),
              audioTracks == Array(first...last) else { return nil }
        let end = Int(bytes[0]) * 256 + Int(bytes[1]) + 2
        guard end <= bytes.count, end >= 4, (end - 4).isMultiple(of: 11) else { return nil }
        // Full TOC descriptors contain session, ADR/control, POINT, and P-MSF.
        let descriptors = stride(from: 4, to: end, by: 11).filter { bytes[$0 + 1] >> 4 == 1 }
        func frames(at index: Int) -> Int {
            (Int(bytes[index + 8]) * 60 + Int(bytes[index + 9])) * 75 + Int(bytes[index + 10])
        }
        var offsets = Array(repeating: 0, count: 100)
        for track in audioTracks {
            guard let index = descriptors.first(where: { Int(bytes[$0 + 3]) == track && bytes[$0 + 1] & 4 == 0 })
            else { return nil }
            offsets[track] = frames(at: index)
        }
        guard let finalTrack = descriptors.first(where: { Int(bytes[$0 + 3]) == last && bytes[$0 + 1] & 4 == 0 }),
              let leadOut = descriptors.first(where: { bytes[$0] == bytes[finalTrack] && bytes[$0 + 3] == 0xA2 })
        else { return nil }
        offsets[0] = frames(at: leadOut)
        guard offsets[0] > offsets[last] else { return nil }

        let encodedTOC = String(format: "%02X%02X", first, last)
            + offsets.map { String(format: "%08X", $0) }.joined()
        let digest = Data(Insecure.SHA1.hash(data: Data(encodedTOC.utf8))).base64EncodedString()
        let id = digest.replacingOccurrences(of: "+", with: ".")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "-")
        let query = ([first, last, offsets[0]] + offsets[first...last])
            .map(String.init).joined(separator: " ")
        return Self(id: id, query: query)
    }
}
