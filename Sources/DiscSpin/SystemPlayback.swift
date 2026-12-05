import AppKit
import MediaPlayer

@MainActor
final class SystemPlayback {
    struct Track: Equatable {
        let title: String
        let artist: String?
        let album: String
        let artwork: NSImage?
        let duration: TimeInterval
        let position: TimeInterval
        let state: MPNowPlayingPlaybackState
        let advancing: Bool
        let hasNext: Bool
    }

    private let commands = MPRemoteCommandCenter.shared()
    private let nowPlaying = MPNowPlayingInfoCenter.default()
    private var lastTrack: Track?
    private var mediaArtwork: MPMediaItemArtwork?

    func register(player: Player) {
        bind(commands.togglePlayPauseCommand) { [weak player] in player?.toggle() }
        bind(commands.playCommand) { [weak player] in
            if let player, !player.playing { player.toggle() }
        }
        bind(commands.pauseCommand) { [weak player] in
            if let player, player.playing { player.toggle() }
        }
        bind(commands.stopCommand) { [weak player] in player?.stop() }
        bind(commands.previousTrackCommand) { [weak player] in player?.previous() }
        bind(commands.nextTrackCommand) { [weak player] in player?.next() }
        let seek: @Sendable (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus = { [weak player] event in
            guard let position = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime,
                  position.isFinite else { return .commandFailed }
            Task { @MainActor in player?.seek(position) }
            return .success
        }
        commands.changePlaybackPositionCommand.addTarget(handler: seek)
        setEnabled(for: nil)
    }

    func publish(_ track: Track?) {
        guard track != lastTrack else { return }
        if track?.artwork !== lastTrack?.artwork {
            mediaArtwork = track?.artwork.flatMap(Self.makeArtwork)
        }
        lastTrack = track
        setEnabled(for: track)
        guard let track else {
            nowPlaying.playbackState = .stopped
            nowPlaying.nowPlayingInfo = nil
            return
        }

        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyAlbumTitle: track.album,
            MPMediaItemPropertyPlaybackDuration: track.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: track.position,
            MPNowPlayingInfoPropertyPlaybackRate: track.advancing ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue
        ]
        if let artist = track.artist { info[MPMediaItemPropertyArtist] = artist }
        if let mediaArtwork { info[MPMediaItemPropertyArtwork] = mediaArtwork }
        nowPlaying.nowPlayingInfo = info
        nowPlaying.playbackState = track.state
    }

    private static func makeArtwork(from image: NSImage) -> MPMediaItemArtwork? {
        guard let pixels = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let size = CGSize(width: pixels.width, height: pixels.height)
        let handler: @Sendable (CGSize) -> NSImage = { requested in
            let scale = min(requested.width / size.width, requested.height / size.height, 1)
            let fitted = scale > 0 ? CGSize(width: size.width * scale, height: size.height * scale) : size
            return NSImage(cgImage: pixels, size: fitted)
        }
        return MPMediaItemArtwork(boundsSize: size, requestHandler: handler)
    }

    private func bind(_ command: MPRemoteCommand, action: @escaping @MainActor @Sendable () -> Void) {
        let handler: @Sendable (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus = { _ in
            Task { @MainActor in action() }
            return .success
        }
        command.addTarget(handler: handler)
    }

    private func setEnabled(for track: Track?) {
        let hasTrack = track != nil
        commands.togglePlayPauseCommand.isEnabled = hasTrack
        commands.playCommand.isEnabled = hasTrack
        commands.pauseCommand.isEnabled = track?.state == .playing
        commands.stopCommand.isEnabled = hasTrack && track?.state != .stopped
        commands.previousTrackCommand.isEnabled = hasTrack
        commands.nextTrackCommand.isEnabled = track?.hasNext == true
        commands.changePlaybackPositionCommand.isEnabled = hasTrack
    }
}
