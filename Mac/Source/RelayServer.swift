import Foundation
import Network

/// Serves at most one viewer. All session state is confined to the network queue.
final class RelayServer: @unchecked Sendable {
    enum Event {
        case ready(String)
        case pairing(code: String, peer: String)
        case disconnected(String)
        case failure(String)
        case rate(Double, Int)
    }

    private let queue = DispatchQueue(label: "local.screenrelay.network", qos: .userInitiated)
    private let notify: (Event) -> Void
    private var listener: NWListener?
    private var viewer: NWConnection?
    private var cipher: OutboundCipher?
    private var live = false
    private var timer: DispatchSourceTimer?
    private var bytesQueued = 0
    private var bytesSent = 0
    private var framesSent = 0
    private var needsSync = true
    private var name = LocalNetwork.computerName

    init(notify: @escaping (Event) -> Void) { self.notify = notify }

    func start() {
        queue.async { [self] in
            do {
                guard listener == nil else { return }
                let server = try LocalNetwork.listener(port: 47638)
                listener = server
                #if !RELAY_TEST
                server.service = .init(name: name, type: "_screenrelay._tcp")
                server.serviceRegistrationUpdateHandler = { [weak self] change in
                    guard let self, self.listener != nil else { return }
                    if case .add(.service(let name, _, _, _)) = change {
                        self.name = name
                        if self.viewer == nil { self.notify(.ready(name)) }
                    }
                }
                #endif
                server.stateUpdateHandler = { [weak self] state in
                    guard let self, self.listener != nil else { return }
                    switch state {
                    case .ready: self.notify(.ready(self.name))
                    case .failed(let error), .waiting(let error):
                        self.notify(.failure("Сеть недоступна. Проверьте доступ к локальной сети и порт 47638. \(error.localizedDescription)"))
                        self.shutdown()
                    default: break
                    }
                }
                server.newConnectionHandler = { [weak self] connection in
                    guard let self, self.listener != nil, self.viewer == nil,
                          LocalNetwork.allowed(connection.endpoint) else { connection.cancel(); return }
                    self.accept(connection)
                }
                server.start(queue: queue)
            } catch {
                notify(.failure("Не удалось открыть порт 47638. \(error.localizedDescription)"))
            }
        }
    }

    private func accept(_ client: NWConnection) {
        viewer = client
        client.stateUpdateHandler = { [weak self, weak client] state in
            guard let self, let client, client === self.viewer else { return }
            switch state {
            case .ready: self.handshake(client)
            case .failed, .cancelled, .waiting: self.drop()
            default: break
            }
        }
        client.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 8) { [weak self, weak client] in
            guard let self, let client, client === self.viewer, self.cipher == nil else { return }
            self.drop()
        }
    }

    private func read(_ length: Int, from client: NWConnection, then next: @escaping (Data) throws -> Void) {
        client.receive(minimumIncompleteLength: length, maximumLength: length) { [weak self, weak client] data, _, done, error in
            guard let self, let client, self.viewer === client else { return }
            guard error == nil, !done, let data, data.count == length else { self.drop(); return }
            do { try next(data) } catch { self.drop() }
        }
    }

    private func handshake(_ client: NWConnection) {
        read(36, from: client) { [weak self, weak client] hello in
            guard let self, let client else { return }
            let pairing = try Pairing(hello: hello)
            client.send(content: pairing.reply, completion: .contentProcessed { [weak self, weak client] error in
                guard let self, let client, self.viewer === client, error != nil else { return }
                self.drop()
            })
            self.read(65, from: client) { [weak self, weak client] publicKey in
                guard let self, let client else { return }
                let cipher = try pairing.complete(client: publicKey)
                self.cipher = cipher
                var remote = "Android TV"
                if case .hostPort(let host, _) = client.endpoint { remote = String(describing: host) }
                self.notify(.pairing(code: cipher.code, peer: remote))
                // No further uplink data is valid. EOF or an unexpected byte closes the session.
                client.receive(minimumIncompleteLength: 1, maximumLength: 1) { [weak self, weak client] _, _, _, _ in
                    guard let self, let client, self.viewer === client else { return }
                    self.drop()
                }
                self.queue.asyncAfter(deadline: .now() + 60) { [weak self, weak client] in
                    guard let self, let client, self.viewer === client, !self.live else { return }
                    self.drop("Время подтверждения истекло. Подключитесь с ТВ ещё раз.")
                }
            }
        }
    }

    func approve(code: String, format: StreamFormat) {
        queue.async { [self] in
            guard let viewer, cipher?.code == code, !live else { return }
            live = true
            needsSync = true
            send(0, 0, format.descriptor, to: viewer)
            guard self.viewer === viewer else { return }
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + 1, repeating: 1)
            timer.setEventHandler { [weak self, weak viewer] in
                guard let self, let viewer, self.viewer === viewer else { return }
                self.notify(.rate(Double(self.bytesSent) * 8 / 1_000_000, self.framesSent))
                self.bytesSent = 0
                self.framesSent = 0
                if self.bytesQueued == 0 { self.send(4, 0, Data(), to: viewer) }
            }
            self.timer = timer
            timer.resume()
        }
    }

    func push(_ type: UInt8, _ pts: UInt64, _ data: Data) {
        queue.async { [self] in
            guard let viewer, live else { return }
            // Drop late inter-frames as a group until the encoder's next IDR.
            // No holes in the GCM sequence, even under sustained backpressure.
            if bytesQueued > 384 * 1024 {
                if type == 1 || type == 2 { needsSync = true }
                if type != 3 || bytesQueued > 512 * 1024 { return }
            }
            if type == 1 { needsSync = false }
            if type == 2 && needsSync { return }
            send(type, pts, data, to: viewer)
        }
    }

    private func send(_ type: UInt8, _ pts: UInt64, _ data: Data, to client: NWConnection) {
        guard let cipher else { return }
        do {
            let frame = try cipher.seal(type, pts, data)
            let count = frame.count
            bytesQueued += count
            client.send(content: frame, completion: .contentProcessed { [weak self, weak client] error in
                guard let self, let client, self.viewer === client else { return }
                if error != nil { self.drop(); return }
                self.bytesQueued -= count
                self.bytesSent += count
                if type == 1 || type == 2 { self.framesSent += 1 }
            })
        } catch { drop("Не удалось отправить кадр. Подключите телевизор заново.") }
    }

    /// Once the pair code has been displayed, there is no implicit re-pairing.
    private func drop(_ message: String = "Телевизор отключился.") {
        let known = cipher != nil
        viewer?.cancel()
        viewer = nil
        if known {
            shutdown()
            notify(.disconnected(message))
        }
    }

    private func shutdown() {
        timer?.cancel()
        timer = nil
        listener?.cancel()
        listener = nil
        viewer?.cancel()
        viewer = nil
        cipher = nil
        live = false
    }

    func stop() { queue.async { [self] in shutdown() } }
}
