import AppKit
import Foundation
import Combine

@MainActor
final class Player: ObservableObject {
    enum Detail: String, CaseIterable, Identifiable {
        case tracks = "Tracklist"
        case lyrics = "Lyrics"
        var id: Self { self }
    }

    let preferences: Preferences
    let playbackAPI = PlaybackAPI()
    private let audio = CDPlayback()
    private let discord = DiscordPresence()
    private lazy var systemPlayback = SystemPlayback()
    private let musicBrainz = MusicBrainz()
    private let artworkStore = ArtworkStore()
    private let pressingCache = PressingCache()
    private var cacheWriteTask: Task<Void, Never>?
    private var cacheGeneration = 0
    private var cacheEnabled = false
    private var cacheLimit = 0
    private var loadedCover: PressingCache.Cover?
    private var mounted: CDMount?
    private var loadingMount: CDMount?
    private var scanTask: Task<Void, Never>?
    private var loadTask: Task<Void, Never>?
    private var metadataTask: Task<Void, Never>?
    private var pressingLookupTask: Task<Void, Never>?
    private var explicitlySelectedPressing = false
    @Published private(set) var pressingLookupMessage: String?
    @Published private(set) var lookingUpPressing = false
    private var artworkTask: Task<Void, Never>?
    private var discExposureTask: Task<Void, Never>?
    private var lyricsTask: Task<Void, Never>?
    private var clockTask: Task<Void, Never>?
    private var observers: [any NSObjectProtocol] = []
    private var catalogKey: String?
    private var pressingSelection: PressingSelection?
    @Published var choosingPressing = false
    private var artworkKey: String?
    private var lyricKey: URL?
    private var lyricsCache: [URL: Lyrics] = [:]
    private var ending = false
    private var ejecting = false
    private var discordActivity: DiscordActivity?
    private var discordTimingPending = false
    private var trackOccurrence = 0
    @Published private var playbackOrder = PlaybackOrder()

    @Published private(set) var disc: AudioDisc?
    @Published private(set) var mounts: [CDMount] = []
    @Published private(set) var albums: [Album] = []
    @Published private(set) var album: Album? {
        didSet {
            updateDiscordPresence(preserveTiming: true)
            updateSystemPlayback()
        }
    }
    @Published private(set) var artwork: NSImage? {
        didSet {
            if artwork !== oldValue {
                prepareDiscExposures()
                updateSystemPlayback()
            }
        }
    }
    @Published private(set) var discExposures: DiscArtworkExposures?
    @Published private(set) var artworkUnavailable = false
    @Published private(set) var currentIndex = 0
    @Published private(set) var playing = false
    @Published private(set) var hdcd = HDCDStatus.none
    @Published private(set) var elapsed = 0.0
    @Published private(set) var trackDuration = 0.0
    @Published private(set) var discRotation = DiscRotation()
    @Published private(set) var sourceMessage: String?
    @Published private(set) var metadataMessage: String?
    @Published private(set) var lyricMessage: String?
    @Published private(set) var lyrics: Lyrics?
    @Published private(set) var lyricLines: [LyricLine] = []
    @Published var detail: Detail = .tracks { didSet { updateLyrics() } }

    init(preferences: Preferences) {
        self.preferences = preferences
        self.audio.onError = { [weak self] error in
            guard let self else { return }
            self.setPlaying(false)
            self.audio.close()
            self.hdcd = .none
            self.sourceMessage = "Couldn’t read audio. \(error.localizedDescription)"
        }
        preferences.changed = { [weak self] in self?.settingsChanged() }
        settingsChanged()
    }

    var visualizerFrame: VisualizerFrame { audio.visualizerFrame }

    private func prepareDiscExposures() {
        discExposureTask?.cancel()
        discExposureTask = nil
        discExposures = nil
        guard let source = artwork?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        let render = Task.detached(priority: .utility) { DiscArtworkExposures.render(source) }
        discExposureTask = Task { [weak self] in
            let exposures = await withTaskCancellationHandler {
                await render.value
            } onCancel: {
                render.cancel()
            }
            if !Task.isCancelled { self?.discExposures = exposures }
        }
    }

    var track: DiscTrack? { disc?.tracks[safe: currentIndex] }
    var shufflesTracks: Bool { playbackOrder.shuffled }
    var repeatMode: RepeatMode { playbackOrder.repeatMode }
    var canAdvance: Bool { playbackOrder.following(currentIndex, automatic: false) != nil }
    var title: String { album?.title ?? disc?.title ?? "DiscSpin" }
    var artist: String? { album?.artist }
    var canEject: Bool { mounted != nil && !ejecting }
    var isPreview: Bool { disc != nil && mounted == nil }

    func trackTitle(_ index: Int) -> String {
        album?.tracks[safe: index]?.title ?? disc?.tracks[safe: index]?.title ?? ""
    }

    func trackArtist(_ index: Int) -> String? {
        album?.tracks[safe: index]?.artist ?? artist
    }

    func start() {
        guard clockTask == nil else { return }
        systemPlayback.register(player: self)
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.scan() }
            })
        }
        // Periodic discovery also covers a quiet mount and initial spins where the volume is not ready yet.
        scanTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.scan()
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
        clockTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.tick()
                try? await Task.sleep(nanoseconds: 33_000_000)
            }
        }
        updateSystemPlayback()
        configurePlaybackAPI()
    }

    func scanForAudioCDs() {
        if isPreview { clearDisc() }
        scan()
    }

    private func scan() {
        mounts = CDMount.current().sorted { $0.device.localizedStandardCompare($1.device) == .orderedAscending }
        if let mounted, mounts.contains(mounted) { return }
        if let loadingMount, mounts.contains(loadingMount) { return }
        if mounted != nil { clearDisc() }
        if let first = mounts.first {
            select(first)
        } else {
            loadTask?.cancel()
            loadingMount = nil
            sourceMessage = nil
        }
    }

    func select(_ mount: CDMount) {
        guard mount != mounted, mount != loadingMount else { return }
        clearDisc()
        loadingMount = mount
        sourceMessage = "Reading audio CD…"
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) { Result { try mount.readDisc() } }.value
            guard let self, !Task.isCancelled else { return }
            self.loadingMount = nil
            switch result {
            case .success(let disc): self.accept(disc, from: mount)
            case .failure(let error): self.sourceMessage = error.localizedDescription
            }
        }
    }

    private func accept(_ disc: AudioDisc, from mount: CDMount?) {
        mounted = mount
        self.disc = disc
        sourceMessage = nil
        playbackOrder = PlaybackOrder(count: disc.tracks.count, shuffled: preferences.shufflesTracks,
                                      repeatMode: preferences.repeatMode)
        currentIndex = playbackOrder.indices.first ?? 0
        trackDuration = track?.duration ?? 0
        if preferences.autoplay { startTrack(currentIndex) }
        else { updateSystemPlayback() }
        updateMetadata()
    }

    func play(_ index: Int) {
        guard let tracks = disc?.tracks, tracks.indices.contains(index) else { return }
        if shufflesTracks && index != currentIndex {
            playbackOrder = PlaybackOrder(count: tracks.count, shuffled: true, repeatMode: repeatMode, startingAt: index)
        }
        startTrack(index)
    }

    private func startTrack(_ index: Int) {
        guard let tracks = disc?.tracks, let track = tracks[safe: index] else { return }
        ending = false
        currentIndex = index
        hdcd = .none
        elapsed = 0
        trackDuration = track.duration
        sourceMessage = nil
        trackOccurrence = 0
        audio.load(tracks, index: index, playing: true, order: playbackOrder)
        setPlaying(true)
        updateDiscRotation()
        updateSystemPlayback()
        updateDiscordPresence()
        updateLyrics()
    }

    func toggle() {
        guard track != nil else { return }
        if playing {
            audio.pause()
            setPlaying(false)
        } else if ending || !audio.hasTrack {
            startTrack(currentIndex)
        } else {
            audio.resume()
            setPlaying(true)
        }
    }

    func seek(_ time: TimeInterval) {
        guard let tracks = disc?.tracks else { return }
        let target = min(max(0, time), max(0, trackDuration - 0.05))
        trackOccurrence = 0
        audio.load(tracks, index: currentIndex, at: target, playing: playing, order: playbackOrder)
        ending = false
        elapsed = target
        updateDiscRotation()
        updateDiscordPresence()
        updateSystemPlayback()
    }

    func stop() {
        guard track != nil else { return }
        audio.close()
        hdcd = .none
        elapsed = 0
        ending = false
        setPlaying(false)
        updateSystemPlayback()
    }

    func previous() {
        if elapsed <= 3, let index = playbackOrder.preceding(currentIndex) { startTrack(index) }
        else { seek(0) }
    }

    func next() {
        guard let index = playbackOrder.following(currentIndex, automatic: false) else { return }
        startTrack(index)
    }

    func eject() {
        guard let mounted, canEject else { return }
        let wasPlaying = playing
        let position = elapsed
        ejecting = true
        setPlaying(false)
        let released = audio.close()
        Task {
            await released.value
            let result = await Task.detached {
                Result { try NSWorkspace.shared.unmountAndEjectDevice(at: mounted.url) }
            }.value
            ejecting = false
            switch result {
            case .success:
                if self.mounted == mounted { clearDisc() }
                scan()
            case .failure(let error):
                if self.mounted == mounted {
                    seek(position)
                    if wasPlaying { toggle() }
                    sourceMessage = "Couldn’t eject the disc. \(error.localizedDescription)"
                }
            }
        }
    }

    func selectAlbum(_ id: String) {
        guard albums.contains(where: { $0.id == id }) else { return }
        pressingLookupTask?.cancel()
        lookingUpPressing = false
        pressingLookupMessage = nil
        explicitlySelectedPressing = true
        selectAlbum(id, cover: nil, remember: true)
    }

    var canChoosePressing: Bool { disc != nil && !isPreview && preferences.catalog != .off }

    func lookUpPressing(_ id: String) {
        guard canChoosePressing, let disc else { return }
        if albums.contains(where: { $0.id == id }) {
            selectAlbum(id)
            return
        }
        pressingLookupTask?.cancel()
        lookingUpPressing = true
        pressingLookupMessage = nil
        let server = catalogServer
        pressingLookupTask = Task {
            do {
                let match = try await musicBrainz.pressing(server: server, releaseID: id, discID: disc.discID,
                                                            tracks: disc.tracks)
                guard !Task.isCancelled else { return }
                lookingUpPressing = false
                guard let match else {
                    pressingLookupMessage = "No matching CD in that MusicBrainz release."
                    return
                }
                metadataTask?.cancel()
                if let index = albums.firstIndex(where: { $0.id == match.id }) {
                    albums[index] = match
                } else {
                    albums.insert(match, at: 0)
                }
                selectAlbum(match.id)
            } catch {
                guard !Task.isCancelled else { return }
                lookingUpPressing = false
                pressingLookupMessage = "Release lookup failed. \(error.localizedDescription)"
            }
        }
    }

    func cancelPressingLookup() {
        pressingLookupTask?.cancel()
        lookingUpPressing = false
        pressingLookupMessage = nil
    }

    private func selectAlbum(_ id: String, cover: PressingCache.Cover?, remember: Bool) {
        guard let match = albums.first(where: { $0.id == id }) else { return }
        choosingPressing = false
        let sharedDiscID = match.exactPressing && albums.filter(\.exactPressing).count > 1
        metadataMessage = !explicitlySelectedPressing && sharedDiscID ? "Multiple pressings share this Disc ID." : nil
        if album?.id != id {
            loadedCover = cover
            album = match
            updateArtwork()
            updateLyrics()
        }
        if remember { rememberPressing() }
    }

    func refreshMetadata() {
        catalogKey = nil
        artworkKey = nil
        updateMetadata(useCache: false)
    }

    private var catalogServer: String {
        preferences.catalog == .custom ? preferences.musicBrainzURL : ServiceDefaults.musicBrainz
    }

    private var pressingCacheKey: PressingCache.Key? {
        guard preferences.catalog != .off, !isPreview, let toc = disc?.toc else { return nil }
        return PressingCache.Key(toc: toc.query, server: catalogServer)
    }

    private func rememberPressing() {
        guard preferences.usesPressingCache, let key = pressingCacheKey, let album else { return }
        let entry = PressingCache.Entry(toc: key.toc, catalogServer: key.server, matches: albums,
                                       selectedID: album.id, cover: loadedCover,
                                       explicitlySelected: explicitlySelectedPressing)
        let previous = cacheWriteTask
        let generation = cacheGeneration
        cacheWriteTask = Task { [weak self] in
            await previous?.value
            guard let self, self.preferences.usesPressingCache, self.cacheGeneration == generation else { return }
            try? await self.pressingCache.save(entry, for: key, limit: self.preferences.pressingCacheLimitBytes)
        }
    }

    private func clearDisc() {
        mounted = nil
        disc = nil
        playbackOrder = PlaybackOrder(shuffled: preferences.shufflesTracks, repeatMode: preferences.repeatMode)
        currentIndex = 0
        hdcd = .none
        elapsed = 0
        trackDuration = 0
        ending = false
        sourceMessage = nil
        setPlaying(false)
        audio.close()
        updateSystemPlayback()
        catalogKey = nil
        updateMetadata()
    }

    private func settingsChanged() {
        if clockTask != nil { configurePlaybackAPI() }
        updateDiscRotation()
        audio.volume = Float(preferences.volume)
        updatePlaybackOrder()
        if audio.decodesHDCD != preferences.decodesHDCD {
            audio.decodesHDCD = preferences.decodesHDCD
            if audio.hasTrack {
                if !preferences.decodesHDCD {
                    hdcd = HDCDStatus(detected: hdcd.detected, decoded: false, peakExtend: hdcd.peakExtend)
                }
                seek(elapsed)
            }
        }
        audio.measuresVisualizer = playing && preferences.visiblePane == .visualizer
        updateDiscordPresence(preserveTiming: true)
        let enabled = preferences.usesPressingCache
        let limit = preferences.pressingCacheLimitBytes
        if enabled != cacheEnabled || limit != cacheLimit {
            if enabled != cacheEnabled { cacheGeneration += 1 }
            let shouldSave = enabled && !cacheEnabled
            cacheEnabled = enabled
            cacheLimit = limit
            if enabled {
                let generation = cacheGeneration
                let previous = cacheWriteTask
                cacheWriteTask = Task { [weak self] in
                    await previous?.value
                    guard let self, self.cacheGeneration == generation, self.preferences.usesPressingCache else { return }
                    try? await self.pressingCache.trim(to: self.preferences.pressingCacheLimitBytes)
                }
                if shouldSave { rememberPressing() }
            }
        }
        updateMetadata()
        if pressingSelection != preferences.pressingSelection {
            pressingSelection = preferences.pressingSelection
            applyPressingPreference()
        }
        updateArtwork()
        updateLyrics()
    }

    private func updatePlaybackOrder() {
        let shuffleChanged = shufflesTracks != preferences.shufflesTracks
        guard shuffleChanged || repeatMode != preferences.repeatMode else { return }
        if shuffleChanged {
            playbackOrder = PlaybackOrder(count: disc?.tracks.count ?? 0, shuffled: preferences.shufflesTracks,
                                          repeatMode: preferences.repeatMode, startingAt: currentIndex)
        } else {
            playbackOrder.repeatMode = preferences.repeatMode
        }
        if audio.hasTrack && !audio.changeOrder(playbackOrder) { seek(elapsed) }
        updateSystemPlayback()
    }

    private func configurePlaybackAPI() {
        if preferences.playbackAPIEnabled { preferences.preparePlaybackAPIToken() }
        playbackAPI.configure(enabled: preferences.playbackAPIEnabled, token: preferences.playbackAPIToken, player: self)
    }

    var playbackArtwork: Data? {
        guard track != nil, artwork != nil else { return nil }
        return loadedCover?.data
    }

    func playbackSnapshot() -> PlaybackSnapshot {
        let state: PlaybackSnapshot.State
        if track == nil {
            state = loadingMount == nil ? .idle : .loading
        } else if playing {
            state = audio.buffering ? .buffering : .playing
        } else {
            state = ending || !audio.hasTrack ? .stopped : .paused
        }
        let item = track.map {
            PlaybackSnapshot.Track(number: $0.number, title: trackTitle(currentIndex),
                                   artist: trackArtist(currentIndex), album: title, durationSeconds: trackDuration)
        }
        return PlaybackSnapshot(state: state, track: item, positionSeconds: item == nil ? 0 : elapsed,
                                playbackRate: state == .playing ? 1 : 0,
                                sampledAtUnixSeconds: Date().timeIntervalSince1970,
                                artworkPath: playbackArtwork == nil ? nil : PlaybackAPI.artworkPath)
    }

    private func applyPressingPreference() {
        guard !explicitlySelectedPressing, let first = albums.first else { return }
        if preferences.pressingSelection.asksUser(about: albums) {
            choosingPressing = true
            if album == nil { metadataMessage = "Choose a pressing" }
        } else {
            selectAlbum(first.id, cover: nil, remember: true)
        }
    }

    private func updateDiscRotation() {
        let now = Date()
        let simulates = preferences.rotatesDisc && preferences.simulatesDiscRotation
        let rpm = playing && preferences.rotatesDisc
            ? (simulates ? DiscRotation.simulatedRPM(progress: discProgress) : preferences.rpm)
            : 0
        if rpm == 0 && (!simulates && discRotation.isMoving || discRotation.hasFinishedCoasting(at: now)) {
            discRotation.retarget(0, over: 0, at: now)
        } else if abs(rpm - discRotation.targetRPM) >= (simulates ? 1 : 0.001) {
            let ramp = simulates ? (rpm == 0 ? 0.9 : 0.65) : 0
            discRotation.retarget(rpm, over: ramp, at: now)
        }
    }

    private func setPlaying(_ value: Bool) {
        guard value != playing else { return }
        playing = value
        updateDiscRotation()
        audio.measuresVisualizer = value && preferences.visiblePane == .visualizer
        updateDiscordPresence()
        updateSystemPlayback()
    }

    private func updateSystemPlayback() {
        guard clockTask != nil else { return }
        guard track != nil else {
            systemPlayback.publish(nil)
            return
        }
        systemPlayback.publish(SystemPlayback.Track(
            title: trackTitle(currentIndex), artist: trackArtist(currentIndex), album: title,
            artwork: artwork,
            duration: trackDuration, position: elapsed,
            state: playing ? .playing : (ending || !audio.hasTrack ? .stopped : .paused),
            advancing: playing && !audio.buffering,
            hasNext: canAdvance
        ))
    }

    private func updateDiscordPresence(preserveTiming: Bool = false) {
        var activity: DiscordActivity?
        if preferences.discordPresence, DiscordPresence.applicationID != nil, playing, track != nil, trackDuration.isFinite,
           trackDuration > 0, elapsed.isFinite {
            if audio.buffering {
                discordTimingPending = true
                return
            }
            let start = Int64(Date().timeIntervalSince1970 - elapsed)
            let end = start + Int64(trackDuration.rounded())
            let previous = preserveTiming && !discordTimingPending ? discordActivity : nil
            let track = String(trackTitle(currentIndex).prefix(128))
            let subtitle = DiscordActivity.subtitle(artist: trackArtist(currentIndex), album: title)
            let cover = loadedCover.flatMap { $0.server == preferences.artworkURL ? $0.publicURL : nil }
                .flatMap(ArtworkStore.publicCoverURL)
            activity = DiscordActivity(track: track, subtitle: subtitle, cover: cover,
                                       start: previous?.start ?? start, end: previous?.end ?? end)
        }
        discordTimingPending = false
        guard activity != discordActivity else { return }
        discordActivity = activity
        discord.update(activity)
    }

    var discProgress: Double {
        guard let tracks = disc?.tracks else { return 0 }
        let finished = tracks.prefix(currentIndex).reduce(0) { $0 + $1.duration }
        // A shorter recording ends before the edge of the 80-minute program area.
        return min(1, (finished + elapsed) / (80 * 60))
    }

    @Published private(set) var buffering = false

    private func tick() {
        if !playing && discRotation.isMoving { updateDiscRotation() }
        let state = audio.tick()
        let bufferingChanged = buffering != audio.buffering
        if bufferingChanged { buffering = audio.buffering }
        if bufferingChanged && buffering { updateDiscordPresence() }
        guard let state else { return }
        if hdcd != state.hdcd { hdcd = state.hdcd }
        guard playing else { return }
        let advanced = state.occurrence != trackOccurrence
        trackOccurrence = state.occurrence
        if state.index != currentIndex {
            currentIndex = state.index
            updateLyrics()
        }
        let durationChanged = trackDuration != state.duration
        if durationChanged { trackDuration = state.duration }
        if elapsed != state.position { elapsed = state.position }
        if preferences.simulatesDiscRotation { updateDiscRotation() }
        if state.ended {
            ending = true
            setPlaying(false)
            audio.close()
            hdcd = .none
        }
        if !state.ended && preferences.discordPresence && DiscordPresence.applicationID != nil
            && (advanced || discordTimingPending || discordActivity == nil) {
            updateDiscordPresence()
        }
        if !state.ended && (advanced || bufferingChanged || durationChanged) {
            updateSystemPlayback()
        }
    }

    private func updateMetadata(useCache: Bool = true) {
        let server = catalogServer
        let key = disc.map { "\($0.mount.path)|\($0.discID ?? "")|\(preferences.catalog.rawValue)|\(server)" }
        guard key != catalogKey || disc == nil else { return }
        catalogKey = key
        metadataTask?.cancel()
        cancelPressingLookup()
        explicitlySelectedPressing = false
        choosingPressing = false
        albums = []
        loadedCover = nil
        album = nil
        metadataMessage = nil
        updateArtwork()
        updateLyrics()
        guard let disc, !isPreview, preferences.catalog != .off else { return }
        guard let toc = disc.toc else {
            metadataMessage = "Disc ID unavailable"
            return
        }
        metadataMessage = "Looking up album…"
        let cacheKey = PressingCache.Key(toc: toc.query, server: server)
        metadataTask = Task {
            if useCache, preferences.usesPressingCache,
               let saved = await pressingCache.load(cacheKey),
               saved.matches.first(where: { $0.id == saved.selectedID })?.tracks.count == disc.tracks.count {
                guard !Task.isCancelled else { return }
                if preferences.usesPressingCache {
                    albums = saved.preferredMatches
                    explicitlySelectedPressing = saved.explicitlySelected == true
                    if saved.matches.first?.id != albums.first?.id {
                        applyPressingPreference()
                    } else {
                        selectAlbum(saved.selectedID, cover: saved.cover, remember: false)
                    }
                    return
                }
            }
            do {
                try await Task.sleep(nanoseconds: 300_000_000)
                let matches = try await musicBrainz.releases(server: server, toc: toc, tracks: disc.tracks,
                                                              discTitle: disc.title)
                guard !Task.isCancelled else { return }
                albums = matches
                metadataMessage = matches.isEmpty ? "No catalog match" : nil
                applyPressingPreference()
            } catch {
                guard !Task.isCancelled else { return }
                metadataMessage = "Album lookup failed. \(error.localizedDescription)"
            }
        }
    }

    func retryArtwork() {
        artworkKey = nil
        updateArtwork()
    }

    private func updateArtwork() {
        let server = preferences.artworkURL
        let needsPublicURL = preferences.discordPresence && DiscordPresence.applicationID != nil
            && URL(string: server).flatMap(ArtworkStore.publicCoverURL) != nil
        let key = album.map { "\($0.id)|\(server)|\(needsPublicURL)" }
        guard key != artworkKey else { return }
        artworkKey = key
        artworkTask?.cancel()
        artwork = nil
        artworkUnavailable = false
        guard let album, !server.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if let cover = loadedCover, cover.server == server, let image = NSImage(data: cover.data) {
            artwork = image
            if !needsPublicURL || cover.publicURL != nil { return }
        } else {
            loadedCover = nil
        }
        let alternatives = albums.filter {
            album.releaseGroup != nil && $0.releaseGroup == album.releaseGroup && $0.id != album.id
        }.map(\.id)
        artworkTask = Task {
            let cover = try? await artworkStore.cover(server: server, album: album, alternatives: alternatives)
            guard !Task.isCancelled else { return }
            if let cover, let image = NSImage(data: cover.data) {
                artwork = image
                loadedCover = cover
                updateDiscordPresence(preserveTiming: true)
                rememberPressing()
            }
            artworkUnavailable = artwork == nil
        }
    }

    private func updateLyrics() {
        guard detail == .lyrics, preferences.lyricsEnabled, let track,
              let album, let artist = trackArtist(currentIndex), !artist.isEmpty else {
            lyricsTask?.cancel()
            lyricKey = nil
            lyrics = nil
            lyricLines = []
            lyricMessage = !preferences.lyricsEnabled ? "Lyrics are turned off."
                : (track == nil ? "Insert an audio CD to see lyrics." : "Lyrics need a matched album and artist.")
            return
        }
        let url: URL
        let server = preferences.lyricsURL
        let title = trackTitle(currentIndex)
        do {
            url = try Lyrics.request(server: server, track: title,
                                     artist: artist, album: album.title, duration: track.duration)
        } catch {
            lyricsTask?.cancel()
            lyricKey = nil
            lyrics = nil
            lyricLines = []
            lyricMessage = error.localizedDescription
            return
        }
        guard url != lyricKey else { return }
        lyricsTask?.cancel()
        lyricKey = url
        lyrics = nil
        lyricLines = []
        if let cached = lyricsCache[url] {
            applyLyrics(cached)
            return
        }
        lyricMessage = "Finding lyrics…"
        lyricsTask = Task {
            do {
                try await Task.sleep(nanoseconds: 250_000_000)
                let result = try await Lyrics.fetch(url, server: server, track: title, artist: artist,
                                                    duration: track.duration)
                guard !Task.isCancelled else { return }
                lyricsCache[url] = result
                applyLyrics(result)
            } catch {
                guard !Task.isCancelled else { return }
                lyricMessage = "Lyrics unavailable. \(error.localizedDescription)"
            }
        }
    }

    private func applyLyrics(_ result: Lyrics?) {
        lyrics = result
        lyricLines = result?.lines ?? []
        lyricMessage = result?.instrumental == true ? "This track is instrumental." : "No lyrics found for this track."
    }

    #if DEBUG
    func previewDisc(at path: String) throws {
        let mount = CDMount(device: "", url: URL(fileURLWithPath: path, isDirectory: true))
        let fixture = try mount.readDisc()
        accept(fixture, from: nil)
    }
    #endif
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
