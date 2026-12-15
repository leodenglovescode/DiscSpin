import AppKit
import SwiftUI

@available(macOS 26.0, *)
struct DiscSpinApp: App {
    @NSApplicationDelegateAdaptor private var appDelegate: DiscSpinDelegate
    @StateObject private var player: Player

    init() {
        #if DEBUG
        let argument = ProcessInfo.processInfo.arguments.first { $0.hasPrefix("--preview-cd=") }
        let defaults = argument == nil ? .standard : (UserDefaults(suiteName: "com.discspin.player.preview") ?? .standard)
        let player = Player(preferences: Preferences(defaults: defaults))
        if let argument { try? player.previewDisc(at: String(argument.dropFirst("--preview-cd=".count))) }
        #else
        let player = Player(preferences: Preferences())
        #endif
        player.start()
        _player = StateObject(wrappedValue: player)
    }

    var body: some Scene {
        Window("DiscSpin", id: "player") {
            PlayerWindow(player: player)
                .frame(minWidth: 770, minHeight: 525)
        }
        .defaultSize(width: 980, height: 660)
        .commands {
            CommandMenu("Playback") {
                Button(player.playing ? "Pause" : "Play") { player.toggle() }
                    .keyboardShortcut(.space, modifiers: [])
                    .disabled(player.track == nil)
                Button("Previous Track") { player.previous() }
                    .keyboardShortcut(.leftArrow, modifiers: .command)
                    .disabled(player.track == nil)
                Button("Next Track") { player.next() }
                    .keyboardShortcut(.rightArrow, modifiers: .command)
                    .disabled(!player.canAdvance)
                Divider()
                Toggle("Shuffle", isOn: Binding(get: { player.shufflesTracks },
                                                 set: { player.preferences.shufflesTracks = $0 }))
                Picker("Repeat", selection: Binding(get: { player.repeatMode }, set: { player.preferences.repeatMode = $0 })) {
                    ForEach(RepeatMode.allCases, id: \.self) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                Divider()
                Button("Eject Disc") { player.eject() }
                    .keyboardShortcut("e", modifiers: .command)
                    .disabled(!player.canEject)
            }
        }

        Settings {
            SettingsView(preferences: player.preferences, playbackAPI: player.playbackAPI)
        }
    }
}

final class DiscSpinDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

@main
enum DiscSpinLauncher {
    @MainActor static func main() {
        if #available(macOS 26.0, *), !ProcessInfo.processInfo.arguments.contains("--classic-ui") {
            DiscSpinApp.main()
        } else {
            let application = NSApplication.shared
            let delegate = ClassicApplication()
            application.setActivationPolicy(.regular)
            application.delegate = delegate
            withExtendedLifetime(delegate) { application.run() }
        }
    }
}
