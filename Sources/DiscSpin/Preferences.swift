import Foundation
import Observation

enum LeftPane: String, CaseIterable, Identifiable {
    case disc = "Spinning CD"
    case artwork = "Album Cover"
    case visualizer = "Visualizer"
    var id: Self { self }
}

enum PressingSelection: String, CaseIterable, Identifiable {
    case automatic = "Automatic"
    case ask = "Ask me"
    var id: Self { self }

    func asksUser(about matches: [Album]) -> Bool {
        guard self == .ask, let first = matches.first else { return false }
        return matches.count > 1 || !first.exactPressing
    }
}

@MainActor @Observable
final class Preferences {
    private let defaults: UserDefaults
    @ObservationIgnored var changed: (() -> Void)?

    var autoplay: Bool { didSet { save(autoplay, "autoplay") } }
    var glassOpacity: Double { didSet { save(glassOpacity, "glassOpacity") } }
    var rotatesDisc: Bool { didSet { save(rotatesDisc, "rotatesDisc") } }
    var showsReadHead: Bool { didSet { save(showsReadHead, "showsReadHead") } }
    var lyricFontSize: Double { didSet { save(lyricFontSize, "lyricFontSize") } }
    var scrollsLyrics: Bool { didSet { save(scrollsLyrics, "scrollsLyrics") } }
    var rpm: Double { didSet { save(rpm, "rpm") } }
    var visualizer: Bool { didSet { save(visualizer, "visualizer") } }
    var leftPane: LeftPane { didSet { save(leftPane.rawValue, "leftPane") } }
    var pressingSelection: PressingSelection { didSet { save(pressingSelection.rawValue, "pressingSelection") } }
    var usesPressingCache: Bool { didSet { save(usesPressingCache, "usesPressingCache") } }
    var pressingCacheLimitMB: Int { didSet { save(pressingCacheLimitMB, "pressingCacheLimitMB") } }
    var catalog: CatalogProvider { didSet { save(catalog.rawValue, "catalog") } }
    var musicBrainzURL: String { didSet { save(musicBrainzURL, "musicBrainzURL") } }
    var artworkURL: String { didSet { save(artworkURL, "artworkURL") } }
    var lyricsEnabled: Bool { didSet { save(lyricsEnabled, "lyricsEnabled") } }
    var lyricsURL: String { didSet { save(lyricsURL, "lyricsURL") } }
    var volume: Double { didSet { save(volume, "volume") } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            "autoplay": true, "glassOpacity": 0.28, "rpm": 12.0, "visualizer": false,
            "rotatesDisc": true, "showsReadHead": false, "lyricFontSize": 22.0, "scrollsLyrics": true,
            "leftPane": LeftPane.disc.rawValue, "catalog": CatalogProvider.musicBrainz.rawValue, "pressingSelection": PressingSelection.automatic.rawValue,
            "usesPressingCache": true, "pressingCacheLimitMB": 1000,
            "musicBrainzURL": ServiceDefaults.musicBrainz, "artworkURL": ServiceDefaults.artwork,
            "lyricsEnabled": true, "lyricsURL": ServiceDefaults.lyrics, "volume": 0.85
        ])
        autoplay = defaults.bool(forKey: "autoplay")
        glassOpacity = defaults.double(forKey: "glassOpacity")
        rotatesDisc = defaults.bool(forKey: "rotatesDisc")
        showsReadHead = defaults.bool(forKey: "showsReadHead")
        lyricFontSize = defaults.double(forKey: "lyricFontSize")
        scrollsLyrics = defaults.bool(forKey: "scrollsLyrics")
        rpm = defaults.double(forKey: "rpm")
        visualizer = defaults.bool(forKey: "visualizer")
        leftPane = LeftPane(rawValue: defaults.string(forKey: "leftPane") ?? "") ?? .disc
        pressingSelection = PressingSelection(rawValue: defaults.string(forKey: "pressingSelection") ?? "") ?? .automatic
        usesPressingCache = defaults.bool(forKey: "usesPressingCache")
        pressingCacheLimitMB = defaults.integer(forKey: "pressingCacheLimitMB")
        catalog = CatalogProvider(rawValue: defaults.string(forKey: "catalog") ?? "") ?? .musicBrainz
        musicBrainzURL = defaults.string(forKey: "musicBrainzURL") ?? ServiceDefaults.musicBrainz
        artworkURL = defaults.string(forKey: "artworkURL") ?? ServiceDefaults.artwork
        lyricsEnabled = defaults.bool(forKey: "lyricsEnabled")
        lyricsURL = defaults.string(forKey: "lyricsURL") ?? ServiceDefaults.lyrics
        volume = defaults.double(forKey: "volume")
    }

    var pressingCacheLimitBytes: Int {
        min(max(1, pressingCacheLimitMB), Int.max / 1_000_000) * 1_000_000
    }

    var visiblePane: LeftPane {
        leftPane == .visualizer && !visualizer ? .disc : leftPane
    }

    private func save(_ value: Any, _ key: String) {
        defaults.set(value, forKey: key)
        changed?()
    }
}
