import SwiftUI

struct SettingsView: View {
    let preferences: Preferences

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
        }
        .frame(width: 570, height: 360)
    }

    private var playback: some View {
        @Bindable var prefs = preferences
        return Form {
            Section("Audio CDs") {
                Toggle("Play automatically when a CD is inserted", isOn: $prefs.autoplay)
                Text("DiscSpin detects CDs while it’s running. To open DiscSpin when it’s closed, choose it under System Settings › CDs & DVDs.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var appearance: some View {
        @Bindable var prefs = preferences
        return Form {
            Section("Player") {
                Picker("Left panel", selection: Binding(get: { prefs.visiblePane }, set: { prefs.leftPane = $0 })) {
                    ForEach(LeftPane.allCases.filter { $0 != .visualizer || prefs.visualizer }) { pane in
                        Text(pane.rawValue).tag(pane)
                    }
                }
                LabeledContent("Glass opacity") {
                    HStack(spacing: 10) {
                        Slider(value: $prefs.glassOpacity, in: 0...1) { Text("Glass opacity") }
                            .labelsHidden()
                        Text(prefs.glassOpacity, format: .percent.precision(.fractionLength(0)))
                            .monospacedDigit()
                            .frame(width: 58, alignment: .trailing)
                            .accessibilityHidden(true)
                    }
                    .accessibilityElement(children: .contain)
                }
                Toggle("Rotate the CD", isOn: $prefs.rotatesDisc)
                LabeledContent("CD rotation speed") {
                    HStack(spacing: 10) {
                        Slider(value: $prefs.rpm, in: 1...60) { Text("CD rotation speed") }
                            .labelsHidden()
                        Text("\(Int(prefs.rpm.rounded())) RPM")
                            .monospacedDigit()
                            .frame(width: 58, alignment: .trailing)
                            .accessibilityHidden(true)
                    }
                    .accessibilityElement(children: .contain)
                }
                .disabled(!prefs.rotatesDisc)
                Toggle("Show optical reading head", isOn: $prefs.showsReadHead)
            }
            Section("Lyrics") {
                LabeledContent("Font size") {
                    HStack(spacing: 10) {
                        Slider(value: $prefs.lyricFontSize, in: 14...38, step: 1) { Text("Lyrics font size") }
                            .labelsHidden()
                        Text("\(Int(prefs.lyricFontSize)) pt")
                            .monospacedDigit()
                            .frame(width: 58, alignment: .trailing)
                    }
                    .accessibilityElement(children: .contain)
                }
                Toggle("Auto-scroll timed lyrics", isOn: $prefs.scrollsLyrics)
            }
            Section {
                Toggle("Reveal the visualizer", isOn: $prefs.visualizer)
                Text("Adds the visualizer to the left-panel menu.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var providers: some View {
        @Bindable var prefs = preferences
        return Form {
            Section("Album and track metadata") {
                Picker("Provider", selection: $prefs.catalog) {
                    ForEach(CatalogProvider.allCases) { provider in
                        Text(provider.rawValue).tag(provider)
                    }
                }
                Picker("Pressing selection", selection: $prefs.pressingSelection) {
                    ForEach(PressingSelection.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .disabled(prefs.catalog == .off)
                if prefs.catalog == .custom {
                    server("MusicBrainz server", text: $prefs.musicBrainzURL, example: ServiceDefaults.musicBrainz)
                }
                server("Cover Art Archive server", text: $prefs.artworkURL, example: ServiceDefaults.artwork)
                    .disabled(prefs.catalog == .off)
            }
            Section("Lyrics") {
                Toggle("Fetch lyrics from LRCLIB", isOn: $prefs.lyricsEnabled)
                server("LRCLIB server", text: $prefs.lyricsURL, example: ServiceDefaults.lyrics)
                    .disabled(!prefs.lyricsEnabled)
            }
        }
        .formStyle(.grouped)
    }

    private var cacheSettings: some View {
        @Bindable var prefs = preferences
        return Form {
            Section("Pressing and artwork cache") {
                Toggle("Remember selected pressings and artwork", isOn: $prefs.usesPressingCache)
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
