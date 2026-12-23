import Foundation
import Network
import ShelfCore

/// Passes ffmpeg's connections on over IPv4 only, because YouTube often refuses IPv6 and ffmpeg can't be told to avoid it for streamed (m3u8) chunks.
/// It's a small HTTP proxy that only this Mac can reach, only for YouTube's video servers. The video stays encrypted on the way through.
final class IPv4Relay: @unchecked Sendable {
    private let queue = DispatchQueue(label: "local.slopshelf.ipv4-relay")
    private let listener: NWListener
    private let allows: @Sendable (_ host: String, _ port: UInt16) -> Bool
    private var open: [ObjectIdentifier: NWConnection] = [:]   // only touched on `queue`
    private var stopped = false
    private var waiting: CheckedContinuation<Void, Error>?     // only touched on `queue` once listening starts
    private(set) var port: UInt16 = 0

    @Sendable static func isYouTubeVideoServer(_ host: String, _ port: UInt16) -> Bool {
        port == 443 && host.lowercased().hasSuffix(".googlevideo.com")
    }

    static func start(allows: @escaping @Sendable (String, UInt16) -> Bool = isYouTubeVideoServer) async throws -> IPv4Relay {
        let relay = try IPv4Relay(allows: allows)
        try await relay.listen()
        return relay
    }

    private init(allows: @escaping @Sendable (String, UInt16) -> Bool) throws {
        self.allows = allows
        let local = NWParameters.tcp
        local.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: local)
    }

    func stop() {
        queue.async {
            self.stopped = true
            self.listener.cancel()
            for connection in self.open.values { connection.cancel() }
            self.open = [:]
        }
    }

    private func listen() async throws {
        listener.newConnectionHandler = { [weak self] in self?.accept($0) }
        try await withCheckedThrowingContinuation { (ready: CheckedContinuation<Void, Error>) in
            waiting = ready
            listener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    self.port = self.listener.port?.rawValue ?? 0
                    self.waiting?.resume()
                case .failed(let error), .waiting(let error): self.waiting?.resume(throwing: error)
                case .cancelled: self.waiting?.resume(throwing: CancellationError())
                default: return
                }
                self.waiting = nil
            }
            listener.start(queue: queue)
        }
    }

    private func track(_ connection: NWConnection) {
        open[ObjectIdentifier(connection)] = connection
        connection.start(queue: queue)
    }

    private func close(_ connections: NWConnection...) {
        for connection in connections {
            connection.cancel()
            open[ObjectIdentifier(connection)] = nil
        }
    }

    private func accept(_ client: NWConnection) {
        guard !stopped else { return client.cancel() }
        track(client)
        readRequest(client, Data())
    }

    /// "CONNECT host:port HTTP/1.1", then headers up to a blank line
    private func readRequest(_ client: NWConnection, _ sofar: Data) {
        client.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, done, error in
            guard let self else { return client.cancel() }
            let all = sofar + (data ?? Data())
            guard let end = all.range(of: Data("\r\n\r\n".utf8)) else {
                if done || error != nil || all.count > 16_384 { self.close(client) } else { self.readRequest(client, all) }
                return
            }
            let words = String(decoding: all[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")[0].split(separator: " ")
            let target = words.count > 1 ? words[1].split(separator: ":") : []
            guard words.first == "CONNECT", target.count == 2, let port = UInt16(target[1]), self.allows(String(target[0]), port) else {
                return self.reply("403 Forbidden", to: client) { self.close(client) }
            }
            self.connect(client, host: String(target[0]), port: port, early: Data(all[end.upperBound...]))
        }
    }

    private func reply(_ status: String, to client: NWConnection, then: @escaping () -> Void) {
        client.send(content: Data("HTTP/1.1 \(status)\r\n\r\n".utf8), completion: .contentProcessed { _ in then() })
    }

    private func connect(_ client: NWConnection, host: String, port: UInt16, early: Data) {
        let options = NWParameters.tcp
        (options.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
        let server = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port) ?? .https, using: options)
        server.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                self?.reply("200 Connection established", to: client) {
                    if !early.isEmpty { server.send(content: early, completion: .contentProcessed { _ in }) }
                    self?.pass(from: client, to: server)
                    self?.pass(from: server, to: client)
                }
            case .failed(let error), .waiting(let error):
                shelfLog("IPv4 relay couldn't reach \(host): \(error)", category: "VidRippa")
                server.stateUpdateHandler = nil
                self?.reply("502 Bad Gateway", to: client) { self?.close(client, server) }
            default: break
            }
        }
        track(server)
    }

    /// Reads the next piece only once the last one has been sent, so nothing piles up in memory
    private func pass(from: NWConnection, to: NWConnection) {
        from.receive(minimumIncompleteLength: 1, maximumLength: 262_144) { [weak self] data, _, done, error in
            guard let self, error == nil, data != nil || done else { self?.close(from, to); return }
            to.send(content: data, completion: .contentProcessed { error in
                if done || error != nil { self.close(from, to) } else { self.pass(from: from, to: to) }
            })
        }
    }
}
