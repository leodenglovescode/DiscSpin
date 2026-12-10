import Combine
import Foundation
import ImageIO
import Network

struct PlaybackSnapshot: Encodable {
    enum State: String, Encodable { case idle, loading, stopped, paused, buffering, playing }

    struct Track: Encodable {
        let number: Int
        let title: String
        let artist: String?
        let album: String
        let durationSeconds: Double
    }

    let state: State
    let track: Track?
    let positionSeconds: Double
    let playbackRate: Double
    let sampledAtUnixSeconds: Double
    let artworkPath: String?
}

@MainActor
final class PlaybackAPI: ObservableObject {
    enum Status: Equatable {
        case off, starting, ready, failed
    }

    private static let host = "127.0.0.1"
    private static let port: NWEndpoint.Port = 32180
    static let authority = "\(host):\(port.rawValue)"
    static let playbackPath = "/v1/playback"
    static let artworkPath = "/v1/artwork"
    static let url = "http://\(authority)\(playbackPath)"

    @Published private(set) var status = Status.off
    private var listener: NWListener?
    private var clients: [UUID: NWConnection] = [:]
    private var token: String?
    private let headerLimit = 8_192
    private let headerEnd = Data([13, 10, 13, 10])

    func configure(enabled: Bool, token: String?, player: Player) {
        if self.token != token {
            closeClients()
            self.token = token
        }
        guard enabled else {
            stop()
            status = .off
            return
        }
        guard token != nil else {
            stop()
            status = .failed
            return
        }
        guard listener == nil, status != .failed else { return }

        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(Self.host), port: Self.port)
        do {
            let listener = try NWListener(using: parameters)
            self.listener = listener
            status = .starting
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                Task { @MainActor in
                    guard let self, let listener, self.listener === listener else { return }
                    switch state {
                    case .ready: self.status = .ready
                    case .waiting, .failed:
                        self.stop()
                        self.status = .failed
                    default: break
                    }
                }
            }
            listener.newConnectionHandler = { [weak self, weak listener, weak player] connection in
                Task { @MainActor in
                    guard let self, let listener, self.listener === listener, let player else {
                        connection.cancel()
                        return
                    }
                    self.accept(connection, player: player)
                }
            }
            listener.start(queue: .main)
        } catch {
            status = .failed
        }
    }

    private func accept(_ connection: NWConnection, player: Player) {
        guard clients.count < 16 else { connection.cancel(); return }
        let id = UUID()
        clients[id] = connection
        connection.start(queue: .main)
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.close(id) }
        receive(id, data: Data(), player: player)
    }

    private func receive(_ id: UUID, data: Data, player: Player) {
        guard let connection = clients[id] else { return }
        connection.receive(minimumIncompleteLength: 1, maximumLength: headerLimit + 1 - data.count) {
            [weak self, weak player] chunk, _, complete, error in
            Task { @MainActor in
                guard let self, let player, self.clients[id] != nil else { return }
                if error != nil { self.close(id); return }
                var buffer = data
                if let chunk { buffer.append(chunk) }
                if let end = buffer.range(of: self.headerEnd), end.upperBound <= self.headerLimit {
                    self.respond(id, header: buffer[..<end.lowerBound], player: player)
                } else if buffer.count > self.headerLimit {
                    self.send(id, status: "431 Request Header Fields Too Large")
                } else if complete {
                    self.close(id)
                } else {
                    self.receive(id, data: buffer, player: player)
                }
            }
        }
    }

    private func respond(_ id: UUID, header: Data, player: Player) {
        guard let text = String(data: header, encoding: .ascii) else {
            send(id, status: "400 Bad Request")
            return
        }
        let lines = text.components(separatedBy: "\r\n")
        let request = lines[0].split(separator: " ", omittingEmptySubsequences: false)
        var fields: [String: String] = [:]
        for line in lines.dropFirst() {
            let parts = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, !parts[0].isEmpty, !parts[0].contains(where: \.isWhitespace),
                  fields.updateValue(parts[1].trimmingCharacters(in: .whitespaces), forKey: parts[0].lowercased()) == nil else {
                send(id, status: "400 Bad Request")
                return
            }
        }
        guard request.count == 3, request[2] == "HTTP/1.1" || request[2] == "HTTP/1.0",
              fields["host"] == Self.authority, fields["transfer-encoding"] == nil,
              fields["content-length"] == nil || fields["content-length"] == "0" else {
            send(id, status: "400 Bad Request")
            return
        }
        guard fields["origin"] == nil else { send(id, status: "403 Forbidden"); return }
        guard isAuthorized(fields["authorization"]) else {
            send(id, status: "401 Unauthorized", extraHeader: "WWW-Authenticate: Bearer\r\n")
            return
        }
        guard request[0] == "GET" else {
            send(id, status: "405 Method Not Allowed", extraHeader: "Allow: GET\r\n")
            return
        }
        switch request[1] {
        case Substring(Self.playbackPath):
            do {
                let data = try JSONEncoder().encode(player.playbackSnapshot())
                send(id, status: "200 OK", type: "application/json", body: data)
            } catch {
                send(id, status: "500 Internal Server Error")
            }
        case Substring(Self.artworkPath):
            guard let data = player.playbackArtwork else { send(id, status: "404 Not Found"); return }
            send(id, status: "200 OK", type: imageContentType(data), body: data)
        default:
            send(id, status: "404 Not Found")
        }
    }

    private func isAuthorized(_ authorization: String?) -> Bool {
        guard let token, let authorization else { return false }
        let parts = authorization.split(separator: " ", maxSplits: 1)
        guard parts.count == 2, parts[0].lowercased() == "bearer",
              parts[1].utf8.count == token.utf8.count else { return false }
        return zip(parts[1].utf8, token.utf8).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }

    private func imageContentType(_ data: Data) -> String {
        let source = CGImageSourceCreateWithData(data as CFData, nil)
        let type = source.flatMap(CGImageSourceGetType) as String?
        switch type {
        case "public.jpeg": return "image/jpeg"
        case "public.png": return "image/png"
        case "com.compuserve.gif": return "image/gif"
        case "org.webmproject.webp": return "image/webp"
        default: return "application/octet-stream"
        }
    }

    private func send(_ id: UUID, status: String, type: String = "text/plain",
                      extraHeader: String = "", body: Data = Data()) {
        guard let connection = clients[id] else { return }
        let header = "HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\n"
            + "Cache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\nConnection: close\r\n\(extraHeader)\r\n"
        var response = Data(header.utf8)
        response.append(body)
        connection.send(content: response, completion: .contentProcessed { [weak self] _ in
            Task { @MainActor in self?.close(id) }
        })
    }

    private func stop() {
        let previous = listener
        listener = nil
        previous?.cancel()
        closeClients()
    }

    private func closeClients() {
        for connection in clients.values { connection.cancel() }
        clients.removeAll()
    }

    private func close(_ id: UUID) {
        clients.removeValue(forKey: id)?.cancel()
    }
}
