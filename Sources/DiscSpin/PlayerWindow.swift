import SwiftUI

@available(macOS 26.0, *)
struct PlayerWindow: View {
    @ObservedObject var player: Player
    @ObservedObject private var fullscreenBackground: FullscreenBackground
    @State private var isFullscreen = false

    init(player: Player) {
        self.player = player
        fullscreenBackground = player.preferences.fullscreenBackground
    }

    private var usesFullscreenHeader: Bool { isFullscreen && fullscreenBackground.image != nil }

    var body: some View {
        VStack(spacing: 0) {
            if usesFullscreenHeader { fullscreenHeader }
            HStack(spacing: 0) {
                MediaDisplay(player: player)
                    .frame(minWidth: 355, maxWidth: .infinity)
                details
                    .frame(minWidth: 330, maxWidth: .infinity)
            }
            Transport(player: player)
        }
        .background {
            FullscreenBackdrop(background: fullscreenBackground, isFullscreen: isFullscreen,
                               opacity: player.preferences.glassOpacity) {
                Color(nsColor: .windowBackgroundColor)
                    .opacity(player.preferences.glassOpacity)
                    .ignoresSafeArea()
            }
        }
        .background(FullscreenWindowObserver { isFullscreen = $0 }.frame(width: 0, height: 0))
        .containerBackground(.ultraThinMaterial, for: .window)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .toolbarVisibility(usesFullscreenHeader ? .hidden : .automatic, for: .windowToolbar)
        .sheet(isPresented: $player.choosingPressing) {
            PressingPicker(player: player)
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if !usesFullscreenHeader { toolbarControls }
            }
        }
    }

    private var fullscreenHeader: some View {
        HStack(spacing: 8) {
            Text("DiscSpin").font(.headline)
            Spacer()
            HStack(spacing: 8) {
                toolbarControls
                Button("Exit Fullscreen", systemImage: "arrow.down.right.and.arrow.up.left") {
                    NSApp.keyWindow?.toggleFullScreen(nil)
                }
                .help("Exit Fullscreen")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.glass)
            .controlSize(.large)
        }
        .padding(.horizontal, 20)
        .frame(height: 52)
    }

    @ViewBuilder private var toolbarControls: some View {
        CDMenu(player: player)
        Menu {
            Picker("Display", selection: Binding(
                get: { player.preferences.visiblePane },
                set: { player.preferences.leftPane = $0 }
            )) {
                ForEach(LeftPane.allCases.filter { $0 != .visualizer || player.preferences.visualizer }) {
                    Text($0.rawValue).tag($0)
                }
            }
        } label: {
            Label("Left panel", systemImage: "rectangle.lefthalf.inset.filled")
        }
        .help("Change left panel")
        SettingsLink {
            Label("Settings", systemImage: "gearshape")
        }
        .help("DiscSpin Settings")
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 18) {
            header
            Picker("Details", selection: $player.detail) {
                ForEach(Player.Detail.allCases) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .padding(.horizontal, 22)
            if let message = player.sourceMessage, player.disc != nil {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 22)
            }
            Group {
                switch player.detail {
                case .tracks:
                    if let disc = player.disc {
                        tracks(disc)
                    } else {
                        ContentUnavailableView(
                            player.sourceMessage ?? "Insert an audio CD",
                            systemImage: "opticaldisc",
                            description: Text(player.sourceMessage == nil
                                              ? "Connect an optical drive and insert a music CD."
                                              : "Check that macOS can read the disc, then try again.")
                        )
                    }
                case .lyrics:
                    LyricsView(player: player)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.top, 24)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(player.disc == nil ? "Audio CD" : player.title)
                .font(.title.weight(.semibold))
                .lineLimit(2)
                .accessibilityAddTraits(.isHeader)
            if let artist = player.artist {
                Text([artist, player.album?.year].compactMap { $0 }.joined(separator: " · "))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if player.album == nil && !player.albums.isEmpty {
                Button("Choose a pressing…") { player.choosingPressing = true }
                    .buttonStyle(.link)
            } else if let message = player.isPreview ? "Preview audio" : (player.metadataMessage ??
                (player.artworkUnavailable ? "Cover artwork unavailable" : nil)) {
                Text(message).font(.callout).foregroundStyle(.secondary)
            }
        }
        .frame(minHeight: 51, alignment: .topLeading)
        .padding(.horizontal, 22)
    }

    private func tracks(_ disc: AudioDisc) -> some View {
        ScrollView {
            LazyVStack(spacing: 3) {
                ForEach(Array(disc.tracks.enumerated()), id: \.element.id) { index, track in
                    let selected = player.currentIndex == index
                    Button {
                        player.play(index)
                    } label: {
                        HStack(spacing: 12) {
                            Group {
                                if selected && player.playing {
                                    Image(systemName: "waveform").font(.system(size: 12, weight: .medium))
                                } else {
                                    Text(String(track.number)).font(.callout.monospacedDigit())
                                }
                            }
                            .foregroundStyle(selected ? Color.accentColor : .secondary)
                            .frame(width: 24)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(player.trackTitle(index)).lineLimit(1)
                                if let artist = player.trackArtist(index), artist != player.artist {
                                    Text(artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                            Spacer()
                            Text(formatTime(track.duration))
                                .font(.callout.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 10)
                        .frame(minHeight: 37)
                        .background {
                            if selected { RoundedRectangle(cornerRadius: 8).fill(.tint.opacity(0.12)) }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .help("Play \(player.trackTitle(index))")
                }
            }
            .padding(.horizontal, 13)
            .padding(.bottom, 12)
        }
    }
}

@available(macOS 26.0, *)
private struct CDMenu: View {
    @ObservedObject var player: Player

    var body: some View {
        Menu {
            Button("Scan for Audio CDs", systemImage: "arrow.clockwise") { player.scanForAudioCDs() }
            Button("Eject Disc", systemImage: "eject") { player.eject() }.disabled(!player.canEject)
            if player.mounts.count > 1 {
                Menu("Select Audio CD") {
                    ForEach(player.mounts, id: \.self) { mount in
                        Button(mount.url.lastPathComponent) { player.select(mount) }
                    }
                }
            }
            Divider()
            Button("Refresh Album Match", systemImage: "arrow.clockwise") { player.refreshMetadata() }
                .disabled(player.disc == nil || player.isPreview || player.preferences.catalog == .off)
            if player.artworkUnavailable {
                Button("Retry Cover Artwork", systemImage: "photo") { player.retryArtwork() }
            }
            if player.canChoosePressing {
                Button("Choose Pressing…", systemImage: "opticaldisc") { player.choosingPressing = true }
            }
        } label: {
            Label("Audio CD", systemImage: "opticaldisc")
        }
        .help("Audio CD and album options")
    }
}

@available(macOS 26.0, *)
private struct PressingPicker: View {
    @ObservedObject var player: Player
    @Environment(\.dismiss) private var dismiss
    @State private var selected: String?
    @State private var query = ""

    private var matches: [Album] {
        player.albums.filter { $0.matchesPressingFilter(query) || $0.id == MusicBrainz.releaseID(from: query) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Choose a pressing").font(.title2.bold())
            if player.albums.filter(\.exactPressing).count > 1 {
                Text("These pressings share a Disc ID. Compare the year, region, and barcode on your copy.")
                    .foregroundStyle(.secondary)
            }
            PressingSearch(player: player, query: $query)
            List(selection: $selected) {
                ForEach(matches, id: \.id) { album in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(album.title).fontWeight(.semibold)
                            if let artist = album.artist {
                                Text(artist).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if album.id == player.albums.first?.id {
                                Text("Suggested").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        if let edition = album.edition {
                            Text(edition).font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 5)
                    .tag(album.id)
                }
            }
            .border(.quaternary)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Use Pressing") {
                    if let selected { player.selectAlbum(selected) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!matches.contains { $0.id == selected } || player.lookingUpPressing)
            }
        }
        .padding(22)
        .frame(width: 555, height: 420)
        .onAppear { selected = player.album?.id ?? player.albums.first?.id }
    }
}

@available(macOS 26.0, *)
private struct LyricsView: View {
    @ObservedObject var player: Player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    private var currentLine: Int? {
        player.lyrics?.activeLine(at: player.elapsed)
    }

    private var scrollTarget: Int? {
        guard player.preferences.scrollsLyrics else { return nil }
        return currentLine ?? player.lyricLines.last { $0.time <= player.elapsed }?.id ?? player.lyricLines.first?.id
    }

    var body: some View {
        if player.lyrics?.instrumental == true {
            unavailable
        } else if !player.lyricLines.isEmpty {
            let current = currentLine
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 15) {
                        ForEach(player.lyricLines) { line in
                            if line.text.isEmpty {
                                Color.clear.frame(height: 8).id(line.id).accessibilityHidden(true)
                            } else {
                                Button { player.seek(line.time) } label: {
                                    lineLabel(line, isCurrent: current == line.id)
                                        .font(.system(size: player.preferences.lyricFontSize, weight: .semibold))
                                        .foregroundStyle(colorScheme == .dark ? Color.white : Color.primary)
                                        .opacity(current == line.id ? 1 : 0.58)
                                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.26), value: current == line.id)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .buttonStyle(.plain)
                                .help("Seek to \(formatTime(line.time))")
                                .id(line.id)
                            }
                        }
                    }
                    .padding(.horizontal, 22)
                    .padding(.vertical, 10)
                }
                .onChange(of: scrollTarget, initial: true) { previous, line in
                    guard let line else { return }
                    withAnimation(reduceMotion || previous == nil ? nil : .easeInOut(duration: 0.38)) {
                        proxy.scrollTo(line, anchor: .center)
                    }
                }
            }
        } else if let text = player.lyrics?.plainLyrics, !text.isEmpty {
            ScrollView {
                Text(text)
                    .font(.system(size: player.preferences.lyricFontSize))
                    .lineSpacing(5)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 10)
            }
        } else {
            unavailable
        }
    }

    @ViewBuilder
    private func lineLabel(_ line: LyricLine, isCurrent: Bool) -> some View {
        if !line.words.isEmpty {
            let word = isCurrent ? line.activeWord(at: player.elapsed) : nil
            line.words.enumerated().reduce(Text(verbatim: "")) { result, entry in
                let segment = Text(verbatim: entry.element.text).customAttribute(LyricSegment(index: entry.offset))
                return Text("\(result)\(segment)")
            }
            .textRenderer(LyricWordRenderer(activeWord: word,
                                            emphasis: word.map { emphasis(for: line.words[$0]) } ?? 0,
                                            glow: colorScheme == .dark ? .white : .accentColor,
                                            reducesMotion: reduceMotion))
            .accessibilityLabel(Text(verbatim: line.text))
        } else {
            Text(verbatim: line.text)
        }
    }

    private func emphasis(for word: LyricWord) -> Double {
        let edge = min(0.11, (word.end - word.start) / 3)
        guard edge > 0 else { return 0 }
        let fraction = min(1, max(0, min(player.elapsed - word.start, word.end - player.elapsed) / edge))
        return fraction * fraction * (3 - 2 * fraction)
    }

    private var unavailable: some View {
        VStack(spacing: 12) {
            if player.lyricMessage == "Finding lyrics…" {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: "quote.bubble").font(.system(size: 26, weight: .light))
            }
            Text(player.lyricMessage ?? "No lyrics available.")
                .font(.callout)
                .multilineTextAlignment(.center)
        }
        .foregroundStyle(.secondary)
        .padding(22)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

@available(macOS 26.0, *)
private struct LyricSegment: TextAttribute {
    let index: Int
}

@available(macOS 26.0, *)
private struct LyricWordRenderer: TextRenderer {
    let activeWord: Int?
    let emphasis: Double
    let glow: Color
    let reducesMotion: Bool

    var displayPadding: EdgeInsets { EdgeInsets(top: 8, leading: 10, bottom: 8, trailing: 10) }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            for run in line {
                var drawing = context
                if let activeWord, run[LyricSegment.self]?.index == activeWord {
                    let intensity = reducesMotion ? 0.7 : emphasis
                    if !reducesMotion {
                        let center = run.typographicBounds.rect
                        let scale = 1 + intensity * 0.08
                        drawing.translateBy(x: center.midX, y: center.midY - 1.5 * intensity)
                        drawing.scaleBy(x: scale, y: scale)
                        drawing.translateBy(x: -center.midX, y: -center.midY)
                    }
                    drawing.opacity = 0.87 + intensity * 0.13
                    drawing.addFilter(.shadow(color: glow.opacity(0.48 * intensity), radius: 5))
                } else {
                    drawing.opacity = 0.87
                }
                drawing.draw(run)
            }
        }
    }
}

@available(macOS 26.0, *)
private struct Transport: View {
    @ObservedObject var player: Player
    @State private var scrubbing = false
    @State private var scrubTime = 0.0
    @State private var showingVolume = false

    var body: some View {
        HStack(spacing: 24) {
            nowPlaying
                .frame(width: 170, alignment: .leading)
            HStack(spacing: 9) {
                Button {
                    player.preferences.shufflesTracks.toggle()
                } label: {
                    Label("Shuffle", systemImage: "shuffle")
                        .foregroundStyle(player.shufflesTracks ? Color.accentColor : Color.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityValue(player.shufflesTracks ? "On" : "Off")
                .help(player.shufflesTracks ? "Turn shuffle off" : "Turn shuffle on")
                Button(action: player.previous) {
                    Label("Previous Track", systemImage: "backward.end.fill")
                }
                .buttonStyle(.plain)
                .disabled(player.track == nil)
                Button(action: player.toggle) {
                    Label(player.playing ? "Pause" : "Play", systemImage: player.playing ? "pause.fill" : "play.fill")
                        .frame(width: 25)
                }
                .buttonStyle(.plain)
                .font(.title2)
                .disabled(player.track == nil)
                Button(action: player.next) {
                    Label("Next Track", systemImage: "forward.end.fill")
                }
                .buttonStyle(.plain)
                .disabled(!player.canAdvance)
                Button {
                    player.preferences.repeatMode = player.repeatMode.next
                } label: {
                    Label(player.repeatMode.title, systemImage: player.repeatMode == .track ? "repeat.1" : "repeat")
                        .foregroundStyle(player.repeatMode == .off ? Color.secondary : Color.accentColor)
                }
                .buttonStyle(.plain)
                .help("\(player.repeatMode.title). Click for \(player.repeatMode.next.title.lowercased()).")
            }
            .labelStyle(.iconOnly)
            .font(.callout)
            progress
            Button {
                showingVolume.toggle()
            } label: {
                Label("Volume", systemImage: player.preferences.volume == 0 ? "speaker.slash" : "speaker.wave.2")
                    .labelStyle(.iconOnly)
                    .frame(width: 23)
            }
            .buttonStyle(.plain)
            .help("Volume")
            .popover(isPresented: $showingVolume) {
                HStack {
                    Button(player.preferences.volume == 0 ? "Unmute" : "Mute",
                           systemImage: player.preferences.volume == 0 ? "speaker.slash" : "speaker") {
                        player.preferences.volume = player.preferences.volume == 0 ? 0.85 : 0
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    Slider(value: Binding(get: { player.preferences.volume },
                                          set: { player.preferences.volume = $0 }), in: 0...1) {
                        Text("Volume")
                    }
                    .labelsHidden()
                }
                .frame(width: 165)
                .padding(14)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 11)
        .glassEffect(.clear.tint(Color(nsColor: .windowBackgroundColor)
            .opacity(player.preferences.glassOpacity * 0.65)), in: .rect(cornerRadius: 18))
        .padding(.horizontal, 17)
        .padding(.vertical, 11)
    }

    private var nowPlaying: some View {
        HStack(spacing: 9) {
            Group {
                if let artwork = player.artwork {
                    Image(nsImage: artwork).resizable().scaledToFill()
                } else {
                    ZStack {
                        Color.secondary.opacity(0.12)
                        Image(systemName: "music.note").foregroundStyle(.secondary)
                    }
                }
            }
            .frame(width: 34, height: 34)
            .clipShape(.rect(cornerRadius: 6))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(player.track == nil ? "No CD" : player.trackTitle(player.currentIndex))
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                if player.buffering {
                    Text("Buffering…").font(.caption).foregroundStyle(.secondary)
                } else if let artist = player.trackArtist(player.currentIndex) {
                    Text(artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
    }

    private var progress: some View {
        HStack(spacing: 7) {
            Text(formatTime(scrubbing ? scrubTime : player.elapsed))
                .frame(width: 38, alignment: .trailing)
            Slider(value: Binding(
                get: { min(scrubbing ? scrubTime : player.elapsed, max(player.trackDuration, 1)) },
                set: { time in
                    if scrubbing { scrubTime = time }
                    else { player.seek(time) }
                }
            ), in: 0...max(player.trackDuration, 1), onEditingChanged: { editing in
                if editing { scrubTime = player.elapsed }
                else if scrubbing { player.seek(scrubTime) }
                scrubbing = editing
            }) {
                Text("Playback position")
            }
            .labelsHidden()
            .disabled(player.trackDuration <= 0)
            Text(formatTime(player.trackDuration))
                .frame(width: 38, alignment: .leading)
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(.secondary)
    }
}

private func formatTime(_ seconds: TimeInterval) -> String {
    let seconds = Int(max(seconds, 0))
    return "\(seconds / 60):" + String(format: "%02d", seconds % 60)
}
