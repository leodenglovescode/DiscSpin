import Foundation
import Combine
import Security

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

@MainActor
final class Preferences: ObservableObject {
    private let defaults: UserDefaults
    var changed: (() -> Void)?
    let fullscreenBackground: FullscreenBackground

    @Published var autoplay: Bool { didSet { save(autoplay, "autoplay") } }
    @Published var shufflesTracks: Bool { didSet { save(shufflesTracks, "shufflesTracks") } }
    @Published var repeatMode: RepeatMode { didSet { save(repeatMode.rawValue, "repeatMode") } }
    @Published var decodesHDCD: Bool { didSet { save(decodesHDCD, "decodesHDCD") } }
    @Published var discordPresence: Bool { didSet { save(discordPresence, "discordPresence") } }
    @Published var playbackAPIEnabled: Bool { didSet { save(playbackAPIEnabled, "playbackAPIEnabled") } }
    @Published private(set) var playbackAPIToken: String?
    @Published var glassOpacity: Double { didSet { save(glassOpacity, "glassOpacity") } }
    @Published var rotatesDisc: Bool { didSet { save(rotatesDisc, "rotatesDisc") } }
    @Published var simulatesDiscRotation: Bool { didSet { save(simulatesDiscRotation, "simulatesDiscRotation") } }
    @Published var showsReadHead: Bool { didSet { save(showsReadHead, "showsReadHead") } }
    @Published var showsAudioQuality: Bool { didSet { save(showsAudioQuality, "showsAudioQuality") } }
    @Published var lyricFontSize: Double { didSet { save(lyricFontSize, "lyricFontSize") } }
    @Published var scrollsLyrics: Bool { didSet { save(scrollsLyrics, "scrollsLyrics") } }
    @Published var rpm: Double { didSet { save(rpm, "rpm") } }
    @Published var visualizer: Bool { didSet { save(visualizer, "visualizer") } }
    @Published var leftPane: LeftPane { didSet { save(leftPane.rawValue, "leftPane") } }
    @Published var pressingSelection: PressingSelection { didSet { save(pressingSelection.rawValue, "pressingSelection") } }
    @Published var usesPressingCache: Bool { didSet { save(usesPressingCache, "usesPressingCache") } }
    @Published var pressingCacheLimitMB: Int { didSet { save(pressingCacheLimitMB, "pressingCacheLimitMB") } }
    @Published var catalog: CatalogProvider { didSet { save(catalog.rawValue, "catalog") } }
    @Published var musicBrainzURL: String { didSet { save(musicBrainzURL, "musicBrainzURL") } }
    @Published var artworkURL: String { didSet { save(artworkURL, "artworkURL") } }
    @Published var lyricsEnabled: Bool { didSet { save(lyricsEnabled, "lyricsEnabled") } }
    @Published var lyricsURL: String { didSet { save(lyricsURL, "lyricsURL") } }
    @Published var volume: Double { didSet { save(volume, "volume") } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        fullscreenBackground = FullscreenBackground(defaults: defaults)
        defaults.register(defaults: [
            "autoplay": true, "glassOpacity": 0.28, "rpm": 12.0, "visualizer": false,
            "shufflesTracks": false, "repeatMode": RepeatMode.off.rawValue,
            "decodesHDCD": true,
            "discordPresence": false,
            "playbackAPIEnabled": false,
            "rotatesDisc": true, "simulatesDiscRotation": false, "showsReadHead": false, "showsAudioQuality": true,
            "lyricFontSize": 22.0, "scrollsLyrics": true,
            "leftPane": LeftPane.disc.rawValue, "catalog": CatalogProvider.musicBrainz.rawValue, "pressingSelection": PressingSelection.automatic.rawValue,
            "usesPressingCache": true, "pressingCacheLimitMB": 1000,
            "musicBrainzURL": ServiceDefaults.musicBrainz, "artworkURL": ServiceDefaults.artwork,
            "lyricsEnabled": true, "lyricsURL": ServiceDefaults.lyrics, "volume": 0.85
        ])
        autoplay = defaults.bool(forKey: "autoplay")
        shufflesTracks = defaults.bool(forKey: "shufflesTracks")
        repeatMode = RepeatMode(rawValue: defaults.string(forKey: "repeatMode") ?? "") ?? .off
        decodesHDCD = defaults.bool(forKey: "decodesHDCD")
        discordPresence = defaults.bool(forKey: "discordPresence")
        playbackAPIEnabled = defaults.bool(forKey: "playbackAPIEnabled")
        playbackAPIToken = defaults.string(forKey: "playbackAPIToken")
        glassOpacity = defaults.double(forKey: "glassOpacity")
        rotatesDisc = defaults.bool(forKey: "rotatesDisc")
        simulatesDiscRotation = defaults.bool(forKey: "simulatesDiscRotation")
        showsReadHead = defaults.bool(forKey: "showsReadHead")
        showsAudioQuality = defaults.bool(forKey: "showsAudioQuality")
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

    func preparePlaybackAPIToken() {
        if playbackAPIToken == nil { generatePlaybackAPIToken() }
    }

    func regeneratePlaybackAPIToken() {
        generatePlaybackAPIToken()
        changed?()
    }

    private func generatePlaybackAPIToken() {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = bytes.withUnsafeMutableBytes { buffer in
            guard let address = buffer.baseAddress else { return errSecParam }
            return SecRandomCopyBytes(kSecRandomDefault, buffer.count, address)
        }
        guard status == errSecSuccess else { return }
        let token = Data(bytes).base64EncodedString()
        defaults.set(token, forKey: "playbackAPIToken")
        playbackAPIToken = token
    }

    private func save(_ value: Any, _ key: String) {
        defaults.set(value, forKey: key)
        changed?()
    }
}
