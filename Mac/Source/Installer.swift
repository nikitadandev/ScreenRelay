import Foundation
import Network

/// Temporary LAN download for the bundled TV app. The request never resolves a file path.
final class APKServer: @unchecked Sendable {
    private let queue = DispatchQueue(label: "local.screenrelay.installer")
    private let apk: Data
    private let onState: (Result<Void, Error>) -> Void
    private var listener: NWListener?
    private var clients = [ObjectIdentifier: NWConnection]()

    init(apk: Data, onState: @escaping (Result<Void, Error>) -> Void) {
        self.apk = apk
        self.onState = onState
    }

    func start() {
        queue.async { [weak self] in
            guard let self, self.listener == nil else { return }
            do {
                let server = try LocalNetwork.listener(port: 8787)
                self.listener = server
                server.stateUpdateHandler = { [weak self, weak server] state in
                    guard let self, let server, server === self.listener else { return }
                    switch state {
                    case .ready: self.onState(.success(()))
                    case .failed(let error), .waiting(let error):
                        self.shutdown()
                        self.onState(.failure(error))
                    default: break
                    }
                }
                server.newConnectionHandler = { [weak self, weak server] client in
                    guard let self, let server, server === self.listener,
                          self.clients.count < 8, LocalNetwork.allowed(client.endpoint) else {
                        client.cancel()
                        return
                    }
                    self.clients[ObjectIdentifier(client)] = client
                    client.start(queue: self.queue)
                    self.read(client, header: Data())
                    self.queue.asyncAfter(deadline: .now() + 15) { [weak self, weak client] in
                        if let client { self?.close(client) }
                    }
                }
                server.start(queue: self.queue)
            } catch {
                self.onState(.failure(error))
            }
        }
    }

    func stop() { queue.async { [self] in shutdown() } }
    deinit { shutdown() }

    private func shutdown() {
        listener?.cancel()
        listener = nil
        for client in clients.values { client.forceCancel() }
        clients.removeAll()
    }

    private func close(_ client: NWConnection) {
        clients.removeValue(forKey: ObjectIdentifier(client))?.cancel()
    }

    private func read(_ client: NWConnection, header: Data) {
        let limit = 8192
        client.receive(minimumIncompleteLength: 1, maximumLength: limit - header.count) {
            [weak self, weak client] data, _, done, error in
            guard let self, let client, self.clients[ObjectIdentifier(client)] != nil else { return }
            guard error == nil, let data, !data.isEmpty else { self.close(client); return }
            let request = header + data
            if request.range(of: Data("\r\n\r\n".utf8)) != nil,
               let lineEnd = request.range(of: Data("\r\n".utf8)) {
                let line = String(decoding: request[..<lineEnd.lowerBound], as: UTF8.self)
                self.respond(client, line: line)
            } else if done || request.count >= limit {
                self.close(client)
            } else {
                self.read(client, header: request)
            }
        }
    }

    private func respond(_ client: NWConnection, line: String) {
        let parts = line.split(separator: " ", omittingEmptySubsequences: false)
        let status: String
        var headers = ["Connection: close", "Cache-Control: no-store", "X-Content-Type-Options: nosniff"]
        if parts.count != 3 || !["HTTP/1.0", "HTTP/1.1"].contains(parts[2]) {
            status = "400 Bad Request"
        } else if parts[0] != "GET" && parts[0] != "HEAD" {
            status = "405 Method Not Allowed"
            headers.append("Allow: GET, HEAD")
        } else if parts[1] != "/" && parts[1] != "/tv.apk" {
            status = "404 Not Found"
        } else {
            status = "200 OK"
            headers.append("Content-Type: application/vnd.android.package-archive")
            headers.append("Content-Disposition: attachment; filename=\"ScreenRelay-TV.apk\"")
        }
        let success = status == "200 OK"
        headers.append("Content-Length: \(success ? apk.count : 0)")
        var response = Data(("HTTP/1.1 \(status)\r\n" + headers.joined(separator: "\r\n") + "\r\n\r\n").utf8)
        if success && parts[0] == "GET" { response.append(apk) }
        client.send(content: response, contentContext: .finalMessage, isComplete: true,
                    completion: .contentProcessed { [weak self, weak client] _ in
            if let client { self?.close(client) }
        })
    }
}
