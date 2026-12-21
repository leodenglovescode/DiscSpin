import AppKit
import SwiftUI

@MainActor
final class ClassicApplication: NSObject, NSApplicationDelegate {
    private lazy var preferences = Preferences()
    private lazy var player = Player(preferences: preferences)
    private var window: NSWindow?
    private var settings: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = menu()
        #if DEBUG
        if let argument = ProcessInfo.processInfo.arguments.first(where: { $0.hasPrefix("--preview-cd=") }) {
            try? player.previewDisc(at: String(argument.dropFirst("--preview-cd=".count)))
        }
        #endif
        player.start()
        showPlayer()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showPlayer()
        return true
    }

    private func makeWindow<Content: View>(_ title: String, width: CGFloat, height: CGFloat,
                                            content: Content) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = title
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: content)
        window.center()
        return window
    }

    @objc private func showPlayer() {
        if window == nil {
            let created = makeWindow("DiscSpin", width: 980, height: 660,
                                     content: ClassicPlayerView(player: player, preferences: preferences))
            created.contentMinSize = NSSize(width: 700, height: 480)
            created.setFrameAutosaveName("DiscSpin Classic Player")
            window = created
        }
        window?.makeKeyAndOrderFront(nil)
        if #available(macOS 14.0, *) { NSApp.activate() }
        else { NSApp.activate(ignoringOtherApps: true) }
    }

    @objc private func showSettings() {
        if settings == nil {
            settings = makeWindow("DiscSpin Settings", width: 530, height: 490,
                                  content: ClassicSettingsView(preferences: preferences, playbackAPI: player.playbackAPI))
        }
        settings?.makeKeyAndOrderFront(nil)
    }

    @objc private func toggle() { player.toggle() }
    @objc private func previous() { player.previous() }
    @objc private func next() { player.next() }
    @objc private func eject() { player.eject() }
    @objc private func scan() { player.scanForAudioCDs() }
    @objc private func refresh() { player.refreshMetadata() }

    private func menu() -> NSMenu {
        let main = NSMenu()
        let app = NSMenuItem()
        main.addItem(app)
        let appMenu = NSMenu()
        app.submenu = appMenu
        appMenu.addItem(withTitle: "About DiscSpin", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        item("Settings…", #selector(showSettings), ",", in: appMenu)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit DiscSpin", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let playback = NSMenuItem()
        main.addItem(playback)
        let playbackMenu = NSMenu(title: "Playback")
        playback.submenu = playbackMenu
        item("Play or Pause", #selector(toggle), " ", in: playbackMenu).keyEquivalentModifierMask = []
        item("Previous Track", #selector(previous), "", in: playbackMenu)
        item("Next Track", #selector(next), "", in: playbackMenu)
        playbackMenu.addItem(.separator())
        item("Scan for Audio CDs", #selector(scan), "", in: playbackMenu)
        item("Refresh Album Match", #selector(refresh), "", in: playbackMenu)
        item("Eject Disc", #selector(eject), "e", in: playbackMenu)

        let window = NSMenuItem()
        main.addItem(window)
        let windowMenu = NSMenu(title: "Window")
        window.submenu = windowMenu
        item("DiscSpin", #selector(showPlayer), "0", in: windowMenu)
        NSApp.windowsMenu = windowMenu
        return main
    }

    @discardableResult
    private func item(_ title: String, _ action: Selector, _ key: String, in menu: NSMenu) -> NSMenuItem {
        let entry = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        entry.target = self
        return entry
    }
}

private struct ClassicPlayerView: View {
    @ObservedObject var player: Player
    @ObservedObject var preferences: Preferences
    @State private var isFullscreen = false
    @State private var pressingQuery = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ClassicMediaView(player: player, preferences: preferences)
                    .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                detail
                    .frame(minWidth: 335, maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            transport
        }
        .background(FullscreenBackdrop(background: preferences.fullscreenBackground, isFullscreen: isFullscreen,
                                       opacity: preferences.glassOpacity) {
            ClassicBackdrop(opacity: preferences.glassOpacity)
        })
        .background(FullscreenWindowObserver { isFullscreen = $0 }.frame(width: 0, height: 0))
        .sheet(isPresented: $player.choosingPressing) { pressingPicker }
    }

    private var detail: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(player.disc == nil ? "Audio CD" : player.title).font(.title).bold()
                    if let artist = player.artist {
                        Text([artist, player.album?.year].compactMap { $0 }.joined(separator: " · "))
                            .foregroundColor(.secondary)
                    }
                }
                Spacer()
                if player.mounts.count > 1 {
                    Picker("Audio CD", selection: Binding(
                        get: { player.disc?.mount ?? player.mounts[0].url },
                        set: { url in
                            if let mount = player.mounts.first(where: { $0.url == url }) { player.select(mount) }
                        }
                    )) {
                        ForEach(player.mounts, id: \.self) { mount in
                            Text(mount.url.lastPathComponent).tag(mount.url)
                        }
                    }
                    .labelsHidden()
                }
                Button("Eject", action: player.eject).disabled(!player.canEject)
            }
            if let message = player.sourceMessage ?? player.metadataMessage {
                Text(message).foregroundColor(.secondary)
            }
            if player.artworkUnavailable {
                Button("Retry cover", action: player.retryArtwork)
            }
            if player.canChoosePressing {
                Button("Choose pressing…") { player.choosingPressing = true }
            }
            HStack {
                Picker("Details", selection: $player.detail) {
                    ForEach(Player.Detail.allCases) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden()
                .pickerStyle(SegmentedPickerStyle())
                Spacer()
            }
            if player.detail == .lyrics {
                if player.lyrics?.plainLyrics != nil || !player.lyricLines.isEmpty {
                    ClassicLyrics(player: player, preferences: preferences)
                } else {
                    emptyMessage(player.lyricMessage ?? "No lyrics available.")
                }
            } else if let disc = player.disc {
                ScrollView {
                    VStack(spacing: 3) {
                        ForEach(Array(disc.tracks.enumerated()), id: \.element.id) { index, track in
                            Button { player.play(index) } label: {
                                HStack(spacing: 10) {
                                    Text(String(track.number)).frame(width: 27)
                                    Text(player.trackTitle(index)).lineLimit(1)
                                    Spacer()
                                    Text(classicTime(track.duration)).foregroundColor(.secondary)
                                }
                                .padding(7)
                                .background(index == player.currentIndex ? Color.accentColor.opacity(0.14) : Color.clear)
                                .cornerRadius(6)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(PlainButtonStyle())
                        }
                    }
                }
            } else {
                emptyMessage("Insert an audio CD.")
            }
        }
        .padding(20)
    }

    private func emptyMessage(_ message: String) -> some View {
        Text(message).foregroundColor(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var transport: some View {
        VStack(spacing: 8) {
            HStack(spacing: 13) {
                Text(player.track.map { _ in player.trackTitle(player.currentIndex) } ?? "No audio CD")
                    .fontWeight(.semibold).lineLimit(1)
                if player.buffering { Text("Buffering…").foregroundColor(.secondary) }
                Spacer()
                Button("Previous", action: player.previous).disabled(player.track == nil)
                Button(player.playing ? "Pause" : "Play", action: player.toggle).disabled(player.track == nil)
                Button("Next", action: player.next)
                    .disabled(!player.canAdvance)
                Toggle("Shuffle", isOn: $preferences.shufflesTracks)
                Picker("Repeat", selection: $preferences.repeatMode) {
                    ForEach(RepeatMode.allCases, id: \.self) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .labelsHidden()
                .frame(width: 125)
                Slider(value: $preferences.volume, in: 0...1) { Text("Volume") }.frame(width: 125)
            }
            ClassicProgress(player: player)
        }
        .padding(15)
    }

    private var pressingPicker: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Choose a pressing").font(.title).bold()
            if player.albums.filter(\.exactPressing).count > 1 {
                Text("These pressings share a Disc ID. Compare the year, region, and barcode on your copy.")
                    .foregroundColor(.secondary)
            }
            PressingSearch(player: player, query: $pressingQuery)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(player.albums.filter { $0.matchesPressingFilter(pressingQuery)
                        || $0.id == MusicBrainz.releaseID(from: pressingQuery) }, id: \.id) { album in
                        Button { player.selectAlbum(album.id) } label: {
                            VStack(alignment: .leading) {
                                Text(album.title).fontWeight(.semibold)
                                Text(album.edition ?? album.artist ?? "Edition undated").foregroundColor(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }.buttonStyle(PlainButtonStyle())
                    }
                }.padding(8)
            }
            HStack {
                Spacer()
                Button("Cancel") { player.choosingPressing = false }
            }
        }
        .padding(20).frame(width: 500, height: 390)
        .onAppear { pressingQuery = "" }
    }
}

private struct ClassicProgress: View {
    @ObservedObject var player: Player
    @State private var dragging = false
    @State private var proposed = 0.0

    var body: some View {
        HStack {
            Text(classicTime(dragging ? proposed : player.elapsed)).frame(width: 42)
            Slider(value: Binding(get: { dragging ? proposed : player.elapsed }, set: {
                if dragging { proposed = $0 }
                else { player.seek($0) }
            }), in: 0...max(player.trackDuration, 1), onEditingChanged: { editing in
                if editing { proposed = player.elapsed }
                else if dragging { player.seek(proposed) }
                dragging = editing
            })
            .disabled(player.track == nil)
            Text(classicTime(player.trackDuration)).frame(width: 42)
        }
        .foregroundColor(.secondary)
    }
}

private struct ClassicBackdrop: NSViewRepresentable {
    let opacity: Double

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .underWindowBackground
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.alphaValue = CGFloat(opacity)
    }
}

private struct ClassicMediaView: View {
    @ObservedObject var player: Player
    @ObservedObject var preferences: Preferences
    var body: some View {
        VStack {
            MediaPaneLayout(showsAudioQuality: preferences.showsAudioQuality, hasAudio: player.track != nil,
                            hdcd: player.hdcd) { side in
                self.display(side: side)
            }
            Picker("Display", selection: Binding(get: { preferences.visiblePane }, set: { preferences.leftPane = $0 })) {
                ForEach(LeftPane.allCases.filter { $0 != .visualizer || preferences.visualizer }) {
                    Text($0.rawValue).tag($0)
                }
            }
            .labelsHidden().padding(.bottom, 12)
        }
    }

    @ViewBuilder private func display(side: CGFloat) -> some View {
        switch preferences.visiblePane {
        case .disc:
            ZStack {
                RotatingDisc(rotation: player.discRotation) { rpm in
                    ZStack {
                        if let art = player.artwork {
                            DiscArtwork(image: art, exposures: player.discExposures, rpm: rpm)
                        } else {
                            Circle().fill(AngularGradient(gradient: Gradient(colors: [
                                Color(red: 0.48, green: 0.51, blue: 0.68), Color(red: 0.90, green: 0.92, blue: 0.99),
                                Color(red: 0.50, green: 0.70, blue: 0.85), Color(red: 0.88, green: 0.74, blue: 0.93),
                                Color(red: 0.48, green: 0.51, blue: 0.68)
                            ]), center: .center))
                        }
                        Circle().fill(Color(white: 0.58)).frame(width: side * 0.23, height: side * 0.23)
                    }
                    .frame(width: side, height: side)
                    .mask(ClassicDiscMask().fill(style: FillStyle(eoFill: true)))
                }
                if preferences.showsReadHead && player.disc != nil {
                    let radius = sqrt(625 + player.discProgress * (3364 - 625)) * side / 120
                    Circle().fill(Color.black.opacity(0.55)).frame(width: side * 0.042, height: side * 0.042)
                        .overlay(Circle().stroke(Color.white.opacity(0.45))).offset(y: radius)
                }
            }
        case .artwork:
            if let art = player.artwork {
                Image(nsImage: art).resizable().scaledToFill()
                    .frame(width: side, height: side).clipped().cornerRadius(10)
            } else {
                Text("No cover artwork").foregroundColor(.secondary)
                    .frame(width: side, height: side)
            }
        case .visualizer:
            AudioVisualizer(playing: player.playing) { player.visualizerFrame }
        }
    }
}

private struct ClassicDiscMask: Shape {
    func path(in rect: CGRect) -> Path {
        let hole = rect.width * 0.097
        var path = Path(ellipseIn: rect)
        path.addEllipse(in: CGRect(x: rect.midX - hole / 2, y: rect.midY - hole / 2, width: hole, height: hole))
        return path
    }
}

private struct ClassicLyrics: NSViewRepresentable {
    @ObservedObject var player: Player
    @ObservedObject var preferences: Preferences
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    final class Coordinator {
        var lastText = ""
        var lastLine: Int?
        var lastWordRange: NSRange?
        var lastSize = 0.0
        var lastScrollsLyrics = false
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        let text = scroll.documentView as? NSTextView
        text?.drawsBackground = false
        text?.isEditable = false
        text?.textContainerInset = NSSize(width: 0, height: 8)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let text = scroll.documentView as? NSTextView else { return }
        let lines = player.lyricLines
        let active = player.lyrics?.activeLine(at: player.elapsed)
        let lyrics = lines.isEmpty ? (player.lyrics?.plainLyrics ?? "") : lines.map(\.text).joined(separator: "\n")
        let size = preferences.lyricFontSize
        let scrolls = preferences.scrollsLyrics && !lines.isEmpty
        let coordinator = context.coordinator
        let location = active.map { index in
            lines.prefix(index).reduce(0) { $0 + $1.text.utf16.count + 1 }
        }
        let wordRange = active.flatMap { index -> NSRange? in
            let line = lines[index]
            guard let location, let word = line.activeWord(at: player.elapsed) else { return nil }
            let offset = line.words.prefix(word).reduce(0) { $0 + $1.text.utf16.count }
            return NSRange(location: location + offset, length: line.words[word].text.utf16.count)
        }
        guard lyrics != coordinator.lastText || active != coordinator.lastLine || size != coordinator.lastSize ||
              wordRange != coordinator.lastWordRange || scrolls != coordinator.lastScrollsLyrics else { return }
        let lyricsChanged = coordinator.lastText != lyrics
        let selectionChanged = coordinator.lastLine != active || coordinator.lastText != lyrics || !coordinator.lastScrollsLyrics
        coordinator.lastText = lyrics
        coordinator.lastLine = active
        coordinator.lastWordRange = wordRange
        coordinator.lastSize = size
        coordinator.lastScrollsLyrics = scrolls

        let style = NSMutableParagraphStyle()
        style.paragraphSpacing = 9
        let attributed = NSMutableAttributedString(string: lyrics, attributes: [
            .font: NSFont.systemFont(ofSize: CGFloat(size), weight: lines.isEmpty ? .regular : .semibold),
            .foregroundColor: lines.isEmpty ? NSColor.labelColor : NSColor.secondaryLabelColor,
            .paragraphStyle: style
        ])
        var activeRange: NSRange?
        if let active, let location {
            let range = NSRange(location: location, length: (lines[active].text as NSString).length)
            attributed.addAttribute(.foregroundColor, value: NSColor.labelColor, range: range)
            activeRange = range
        }
        if let wordRange {
            let glow = NSShadow()
            glow.shadowBlurRadius = 5
            glow.shadowColor = NSColor.labelColor.withAlphaComponent(0.35)
            attributed.addAttributes([.shadow: glow, .strokeWidth: -1], range: wordRange)
        }
        text.textStorage?.setAttributedString(attributed)
        if scrolls && selectionChanged, let activeRange, activeRange.length > 0 {
            scrollToLine(activeRange, text: text, scroll: scroll, animated: !reduceMotion && !lyricsChanged)
        }
    }

    private func scrollToLine(_ range: NSRange, text: NSTextView, scroll: NSScrollView, animated: Bool) {
        guard let layout = text.layoutManager, let container = text.textContainer else { return }
        layout.ensureLayout(for: container)
        let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        let bounds = layout.boundingRect(forGlyphRange: glyphs, in: container)
        let clip = scroll.contentView
        let target = NSPoint(x: clip.bounds.minX, y: bounds.midY + text.textContainerOrigin.y - clip.bounds.height / 2)
        let origin = clip.constrainBoundsRect(NSRect(origin: target, size: clip.bounds.size)).origin
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.38
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                clip.animator().setBoundsOrigin(origin)
            }
        } else {
            clip.scroll(to: origin)
            scroll.reflectScrolledClipView(clip)
        }
    }
}

private struct ClassicSettingsView: View {
    @ObservedObject var preferences: Preferences
    let playbackAPI: PlaybackAPI

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 13) {
                Text("Playback").font(.headline)
                Toggle("Play automatically when a CD is inserted", isOn: $preferences.autoplay)
                Toggle("Automatically decode HDCD", isOn: $preferences.decodesHDCD)
                Toggle("Rotate the CD", isOn: $preferences.rotatesDisc)
                Toggle("Simulate a real CD player", isOn: $preferences.simulatesDiscRotation)
                    .disabled(!preferences.rotatesDisc)
                Slider(value: $preferences.rpm, in: 1...60) { Text("CD rotation speed") }
                    .disabled(!preferences.rotatesDisc || preferences.simulatesDiscRotation)
                Toggle("Show optical reading head", isOn: $preferences.showsReadHead)
                Toggle("Show audio quality", isOn: $preferences.showsAudioQuality)
                Toggle("Reveal the visualizer", isOn: $preferences.visualizer)
                Slider(value: $preferences.glassOpacity, in: 0...1) { Text("Background opacity") }

                Divider()
                Text("Background image").font(.headline)
                FullscreenBackgroundSettings(background: preferences.fullscreenBackground)

                Divider()
                Text("Discord").font(.headline)
                DiscordPresenceSettings(preferences: preferences)

                Divider()
                Text("Playback API").font(.headline)
                PlaybackAPISettings(preferences: preferences, api: playbackAPI)

                Divider()
                Text("Lyrics").font(.headline)
                Toggle("Auto-scroll timed lyrics", isOn: $preferences.scrollsLyrics)
                Slider(value: $preferences.lyricFontSize, in: 14...38, step: 1) { Text("Lyrics font size") }
                Toggle("Fetch lyrics from LRCLIB", isOn: $preferences.lyricsEnabled)
                TextField("LRCLIB server", text: $preferences.lyricsURL)

                Divider()
                Text("Album metadata").font(.headline)
                Picker("Provider", selection: $preferences.catalog) {
                    ForEach(CatalogProvider.allCases) { Text($0.rawValue).tag($0) }
                }
                if preferences.catalog == .custom {
                    TextField("MusicBrainz server", text: $preferences.musicBrainzURL)
                }
                Picker("Pressing selection", selection: $preferences.pressingSelection) {
                    ForEach(PressingSelection.allCases) { Text($0.rawValue).tag($0) }
                }
                TextField("Cover Art Archive server", text: $preferences.artworkURL)
                Toggle("Remember selected pressings and artwork", isOn: $preferences.usesPressingCache)
                HStack {
                    Text("Maximum cache size")
                    TextField("1,000", value: $preferences.pressingCacheLimitMB, formatter: NumberFormatter())
                        .frame(width: 100)
                    Text("MB")
                }
                .disabled(!preferences.usesPressingCache)
            }
            .padding(22)
        }
        .frame(minWidth: 500, minHeight: 460)
    }
}

private func classicTime(_ time: TimeInterval) -> String {
    let seconds = Int(max(0, time))
    return "\(seconds / 60):" + String(format: "%02d", seconds % 60)
}
