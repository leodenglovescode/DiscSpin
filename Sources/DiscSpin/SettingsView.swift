import AppKit
import SwiftUI

@available(macOS 26.0, *)
struct SettingsView: View {
    @ObservedObject var preferences: Preferences
    let playbackAPI: PlaybackAPI

    var body: some View {
        TabView {
            Tab("Playback", systemImage: "play.circle") {
                playback
            }
            Tab("Appearance", systemImage: "paintbrush") {
                appearance
            }
            Tab("Providers", systemImage: "network") {
                providers
            }
            Tab("Cache", systemImage: "internaldrive") {
                cacheSettings
            }
            Tab("Playback API", systemImage: "point.3.connected.trianglepath.dotted") {
                Form {
                    Section("Local playback access") {
                        PlaybackAPISettings(preferences: preferences, api: playbackAPI)
                    }
                }
                .formStyle(.grouped)
            }
        }
        .frame(width: 570, height: 360)
    }

    private var playback: some View {
        Form {
            Section("Audio CDs") {
                Toggle("Play automatically when a CD is inserted", isOn: $preferences.autoplay)
                Toggle("Automatically decode HDCD", isOn: $preferences.decodesHDCD)
                Text("DiscSpin detects CDs while it’s running. To open DiscSpin when it’s closed, choose it under System Settings › CDs & DVDs.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Section("Discord") {
                DiscordPresenceSettings(preferences: preferences)
            }
        }
        .formStyle(.grouped)
    }

    private var appearance: some View {
        let prefs = preferences
        return Form {
            Section("Background image") {
                FullscreenBackgroundSettings(background: prefs.fullscreenBackground)
            }
            Section("Player") {
                Picker("Left panel", selection: Binding(get: { prefs.visiblePane }, set: { prefs.leftPane = $0 })) {
                    ForEach(LeftPane.allCases.filter { $0 != .visualizer || prefs.visualizer }) { pane in
                        Text(pane.rawValue).tag(pane)
                    }
                }
                LabeledContent("Glass opacity") {
                    HStack(spacing: 10) {
                        Slider(value: $preferences.glassOpacity, in: 0...1) { Text("Glass opacity") }
                            .labelsHidden()
                        Text(prefs.glassOpacity, format: .percent.precision(.fractionLength(0)))
                            .monospacedDigit()
                            .frame(width: 58, alignment: .trailing)
                            .accessibilityHidden(true)
                    }
                    .accessibilityElement(children: .contain)
                }
                Toggle("Rotate the CD", isOn: $preferences.rotatesDisc)
                Toggle("Simulate a real CD player", isOn: $preferences.simulatesDiscRotation)
                    .disabled(!prefs.rotatesDisc)
                LabeledContent("CD rotation speed") {
                    HStack(spacing: 10) {
                        Slider(value: $preferences.rpm, in: 1...60) { Text("CD rotation speed") }
                            .labelsHidden()
                        Text("\(Int(prefs.rpm.rounded())) RPM")
                            .monospacedDigit()
                            .frame(width: 58, alignment: .trailing)
                            .accessibilityHidden(true)
                    }
                    .accessibilityElement(children: .contain)
                }
                .disabled(!prefs.rotatesDisc || prefs.simulatesDiscRotation)
                Toggle("Show optical reading head", isOn: $preferences.showsReadHead)
                Toggle("Show audio quality", isOn: $preferences.showsAudioQuality)
            }
            Section("Lyrics") {
                LabeledContent("Font size") {
                    HStack(spacing: 10) {
                        Slider(value: $preferences.lyricFontSize, in: 14...38, step: 1) { Text("Lyrics font size") }
                            .labelsHidden()
                        Text("\(Int(prefs.lyricFontSize)) pt")
                            .monospacedDigit()
                            .frame(width: 58, alignment: .trailing)
                    }
                    .accessibilityElement(children: .contain)
                }
                Toggle("Auto-scroll timed lyrics", isOn: $preferences.scrollsLyrics)
            }
            Section {
                Toggle("Reveal the visualizer", isOn: $preferences.visualizer)
                Text("Adds the visualizer to the left-panel menu.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var providers: some View {
        let prefs = preferences
        return Form {
            Section("Album and track metadata") {
                Picker("Provider", selection: $preferences.catalog) {
                    ForEach(CatalogProvider.allCases) { provider in
                        Text(provider.rawValue).tag(provider)
                    }
                }
                Picker("Pressing selection", selection: $preferences.pressingSelection) {
                    ForEach(PressingSelection.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .disabled(prefs.catalog == .off)
                if prefs.catalog == .custom {
                    server("MusicBrainz server", text: $preferences.musicBrainzURL, example: ServiceDefaults.musicBrainz)
                }
                server("Cover Art Archive server", text: $preferences.artworkURL, example: ServiceDefaults.artwork)
                    .disabled(prefs.catalog == .off)
            }
            Section("Lyrics") {
                Toggle("Fetch lyrics from LRCLIB", isOn: $preferences.lyricsEnabled)
                server("LRCLIB server", text: $preferences.lyricsURL, example: ServiceDefaults.lyrics)
                    .disabled(!prefs.lyricsEnabled)
            }
        }
        .formStyle(.grouped)
    }

    private var cacheSettings: some View {
        let prefs = preferences
        return Form {
            Section("Pressing and artwork cache") {
                Toggle("Remember selected pressings and artwork", isOn: $preferences.usesPressingCache)
                LabeledContent("Maximum size") {
                    TextField("Maximum cache size", value: Binding(
                        get: { prefs.pressingCacheLimitMB },
                        set: { prefs.pressingCacheLimitMB = min(max(1, $0), Int.max / 1_000_000) }
                    ), format: .number)
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .frame(width: 100)
                    Text("MB").foregroundStyle(.secondary)
                }
                .disabled(!prefs.usesPressingCache)
                Text("When the cache exceeds this limit, DiscSpin removes the least recently used entries first.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func server(_ label: String, text: Binding<String>, example: String) -> some View {
        LabeledContent(label) {
            TextField(label, text: text, prompt: Text(example))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .frame(minWidth: 205)
                .autocorrectionDisabled()
            Button("Reset", systemImage: "arrow.counterclockwise") { text.wrappedValue = example }
                .labelStyle(.iconOnly)
                .help("Reset \(label) to its default")
                .disabled(text.wrappedValue == example)
        }
    }
}

struct DiscordPresenceSettings: View {
    @ObservedObject var preferences: Preferences

    var body: some View {
        Toggle("Show what I’m listening to on Discord", isOn: $preferences.discordPresence)
            .disabled(DiscordPresence.applicationID == nil)
        if DiscordPresence.applicationID == nil {
            Text("This build has no Discord Application ID.")
                .font(.callout)
                .foregroundColor(.secondary)
        } else if preferences.discordPresence {
            Text("Shares the current track, artist, album, and available public cover art while playing.")
                .font(.callout)
                .foregroundColor(.secondary)
        }
    }
}

struct PlaybackAPISettings: View {
    @ObservedObject var preferences: Preferences
    @ObservedObject var api: PlaybackAPI

    var body: some View {
        Toggle("Enable local playback API", isOn: $preferences.playbackAPIEnabled)
        Text("Apps on this Mac can read playback information using a bearer token.")
            .font(.callout)
            .foregroundColor(.secondary)
        if preferences.playbackAPIEnabled {
            switch api.status {
            case .ready:
                Text(verbatim: PlaybackAPI.url)
                    .font(.system(.caption, design: .monospaced))
                HStack {
                    Button("Copy endpoint") { copy(PlaybackAPI.url) }
                    Button("Copy token") {
                        if let token = preferences.playbackAPIToken { copy(token) }
                    }
                    Button("Regenerate token", action: preferences.regeneratePlaybackAPIToken)
                }
            case .failed:
                Text("Couldn’t start the playback API. Check that port 32180 is free, then turn the API off and on.")
                    .foregroundColor(.secondary)
            case .off, .starting:
                Text("Starting the playback API…").foregroundColor(.secondary)
            }
        }
    }

    private func copy(_ value: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
    }
}
