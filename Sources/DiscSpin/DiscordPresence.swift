import Foundation
import Network

struct DiscordActivity: Equatable, Sendable {
    let track: String
    let subtitle: String
    let cover: URL?
    let start: Int64
    let end: Int64

    static func subtitle(artist: String?, album: String) -> String {
        let album = album.trimmingCharacters(in: .whitespacesAndNewlines)
        let artist = artist?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if artist.isEmpty { return String(album.prefix(128)) }
        if album.isEmpty || artist.caseInsensitiveCompare(album) == .orderedSame {
            return String(artist.prefix(128))
        }
        return String("\(artist) · \(album)".prefix(128))
    }
}

// Discord desktop exposes its RPC protocol over a local Unix socket.
final class DiscordPresence: @unchecked Sendable {
    static let applicationID: String? = {
        guard let value = Bundle.main.object(forInfoDictionaryKey: "DiscordApplicationID") as? String,
              let id = UInt64(value), id > 0 else { return nil }
        return value
    }()

    private let queue = DispatchQueue(label: "com.discspin.discord")
    // All mutable transport state is confined to queue.
    private var desired: DiscordActivity?
    private var connection: NWConnection?
    private var ready = false
    private var remainingPaths: ArraySlice<String> = []
    private var retryScheduled = false

    func update(_ activity: DiscordActivity?) {
        queue.async { [self] in
            guard activity != desired else { return }
            desired = activity
            guard let activity else {
                if let old = connection, ready {
                    sendActivity(nil, to: old, closing: true)
                } else {
                    connection?.cancel()
                }
                connection = nil
                ready = false
                return
            }
            if let connection, ready {
                sendActivity(activity, to: connection)
            } else if connection == nil {
                connect()
            }
        }
    }

    private func connect() {
        guard desired != nil, connection == nil else { return }
        let environment = ProcessInfo.processInfo.environment
        let roots = [environment["XDG_RUNTIME_DIR"], environment["TMPDIR"], environment["TMP"], environment["TEMP"], "/tmp"]
        let paths = roots.compactMap { $0 }.flatMap { root in
            (0...9).map { URL(fileURLWithPath: root).appendingPathComponent("discord-ipc-\($0)").path }
        }
        var seen = Set<String>()
        connect(paths: paths.filter {
            seen.insert($0).inserted && FileManager.default.fileExists(atPath: $0)
        }[...])
    }

    private func connect(paths: ArraySlice<String>) {
        guard let applicationID = Self.applicationID else { return }
        guard let path = paths.first else {
            guard !retryScheduled else { return }
            retryScheduled = true
            queue.asyncAfter(deadline: .now() + 5) { [weak self] in
                guard let self else { return }
                self.retryScheduled = false
                self.connect()
            }
            return
        }
        let socket = NWConnection(to: .unix(path: path), using: .tcp)
        connection = socket
        remainingPaths = paths.dropFirst()
        socket.stateUpdateHandler = { [weak self, weak socket] state in
            guard let self, let socket, self.connection === socket else { return }
            switch state {
            case .ready:
                self.sendJSON(["v": 1, "client_id": applicationID], opcode: 0, to: socket)
                self.receiveHeader(from: socket)
            case .failed, .cancelled:
                self.disconnected(socket)
            default:
                break
            }
        }
        socket.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 2) { [weak self, weak socket] in
            guard let self, let socket, self.connection === socket, !self.ready else { return }
            self.disconnected(socket)
        }
    }

    private func disconnected(_ socket: NWConnection) {
        guard connection === socket else { return }
        let remaining = ready ? [] : remainingPaths
        connection = nil
        ready = false
        socket.cancel()
        if desired != nil { connect(paths: remaining) }
    }

    private func receiveHeader(from socket: NWConnection) {
        socket.receive(minimumIncompleteLength: 8, maximumLength: 8) { [weak self, weak socket] data, _, _, error in
            guard let self, let socket, self.connection === socket else { return }
            guard error == nil, let data, data.count == 8 else {
                self.disconnected(socket)
                return
            }
            let opcode = Self.word(data.prefix(4))
            let length = Int(Self.word(data.suffix(4)))
            guard length <= 65_536 else {
                self.disconnected(socket)
                return
            }
            if length == 0 {
                self.receive(opcode: opcode, payload: Data(), from: socket)
                return
            }
            socket.receive(minimumIncompleteLength: length, maximumLength: length) { [weak self, weak socket] data, _, _, error in
                guard let self, let socket, self.connection === socket else { return }
                guard error == nil, let data, data.count == length else {
                    self.disconnected(socket)
                    return
                }
                self.receive(opcode: opcode, payload: data, from: socket)
            }
        }
    }

    private func receive(opcode: UInt32, payload: Data, from socket: NWConnection) {
        switch opcode {
        case 1:
            let message = (try? JSONSerialization.jsonObject(with: payload)) as? [String: Any]
            if !ready, message?["cmd"] as? String == "DISPATCH", message?["evt"] as? String == "READY" {
                ready = true
                if let desired { sendActivity(desired, to: socket) }
            }
        case 2:
            disconnected(socket)
            return
        case 3:
            send(payload, opcode: 4, to: socket)
        default:
            break
        }
        receiveHeader(from: socket)
    }

    private func sendActivity(_ activity: DiscordActivity?, to socket: NWConnection, closing: Bool = false) {
        let value: Any
        if let activity {
            var payload: [String: Any] = [
                "type": 2, "name": "a CD on DiscSpin", "details": activity.track, "state": activity.subtitle,
                "timestamps": ["start": activity.start, "end": activity.end]
            ]
            if let cover = activity.cover {
                payload["assets"] = ["large_image": cover.absoluteString]
            }
            value = payload
        } else {
            value = NSNull()
        }
        sendJSON([
            "cmd": "SET_ACTIVITY", "nonce": UUID().uuidString,
            "args": ["pid": ProcessInfo.processInfo.processIdentifier, "activity": value]
        ], opcode: 1, to: socket, closing: closing)
    }

    private func sendJSON(_ message: [String: Any], opcode: UInt32, to socket: NWConnection, closing: Bool = false) {
        guard let data = try? JSONSerialization.data(withJSONObject: message) else { return }
        send(data, opcode: opcode, to: socket, closing: closing)
    }

    private func send(_ payload: Data, opcode: UInt32, to socket: NWConnection, closing: Bool = false) {
        var frame = Data()
        for word in [opcode, UInt32(payload.count)] {
            var littleEndian = word.littleEndian
            withUnsafeBytes(of: &littleEndian) { frame.append(contentsOf: $0) }
        }
        frame.append(payload)
        if closing {
            socket.stateUpdateHandler = nil
            queue.asyncAfter(deadline: .now() + 1) { socket.cancel() }
        }
        socket.send(content: frame, completion: .contentProcessed { [weak self, weak socket] error in
            guard let socket else { return }
            if closing {
                socket.cancel()
            } else if error != nil {
                self?.disconnected(socket)
            }
        })
    }

    private static func word(_ bytes: Data.SubSequence) -> UInt32 {
        bytes.enumerated().reduce(0) { $0 | (UInt32($1.element) << ($1.offset * 8)) }
    }
}
