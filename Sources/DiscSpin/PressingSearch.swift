import SwiftUI

struct PressingSearch: View {
    @ObservedObject var player: Player
    @Binding var query: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                TextField("Filter matches or paste a MusicBrainz release link or ID", text: $query)
                    .textFieldStyle(RoundedBorderTextFieldStyle())
                if let id = MusicBrainz.releaseID(from: query) {
                    Button("Use Release") { player.lookUpPressing(id) }
                        .disabled(player.lookingUpPressing)
                }
            }
            if player.lookingUpPressing {
                Text("Looking up release…").font(.caption).foregroundColor(.secondary)
            } else if let message = player.pressingLookupMessage {
                Text(message).font(.caption).foregroundColor(.secondary)
            }
        }
        .onDisappear { player.cancelPressingLookup() }
    }
}
