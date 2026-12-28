import SwiftUI
import ScreenCaptureKit

@MainActor
final class RelayModel: ObservableObject {
    enum Phase { case idle, opening, waiting, pairing, starting, live }

    struct Display: Identifiable {
        let id: CGDirectDisplayID
        let name: String
    }

    @Published var phase: Phase = .idle
    @Published var displays: [Display] = []
    @Published var screenID = CGMainDisplayID()
    @Published var extended = true
    private var desktop: VirtualDesktop?
    @Published var width = 1920
    @Published var fps = 30
    @Published var sizing = Sizing(rawValue: UserDefaults.standard.string(forKey: "sizing") ?? "") ?? .stretch {
        didSet { UserDefaults.standard.set(sizing.rawValue, forKey: "sizing") }
    }
    @Published var sound = true
    @Published var addresses = LocalNetwork.addresses
    @Published var computerName = LocalNetwork.computerName
    @Published var code = ""
    @Published var peer = ""
    @Published var notice: String?
    @Published var isProblem = false
    @Published var needsPermission = false
    @Published var rate = 0.0
    @Published var frameRate = 0
    @Published var since = Date()
    private var generation = UUID()
    private var server: RelayServer?
    private var capture: ScreenCapture?
    private var startTask: Task<Void, Never>?
    private var activity: NSObjectProtocol?

    init() { updateDisplays() }

    var sourceLabel: String { extended ? "ScreenRelay TV" : displays.first { $0.id == screenID }?.name ?? "Выберите экран" }

    func updateDisplays() {
        let current = NSScreen.screens.compactMap { screen -> Display? in
            guard let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value else {
                return nil
            }
            let name = CGDisplayIsBuiltin(id) != 0 ? "Встроенный дисплей" : screen.localizedName
            return Display(id: id, name: name)
        }
        displays = current.filter { $0.id != desktop?.id }
        if extended && phase != .idle {
            if phase == .live && desktop?.ready != true {
                stop("Второй монитор недоступен. Подключите телевизор заново.", problem: true)
            }
            return
        }
        if !current.contains(where: { $0.id == screenID }) {
            if phase != .idle { stop("Экран отключён. Выберите другой экран.", problem: true) }
            screenID = current.first?.id ?? CGMainDisplayID()
        }
        addresses = LocalNetwork.addresses
    }

    func prepare() {
        guard phase == .idle else { return }
        updateDisplays()
        guard !displays.isEmpty else { stop("Не удалось найти подключённый экран.", problem: true); return }
        notice = nil
        needsPermission = false
        isProblem = false
        phase = .opening
        if !CGPreflightScreenCaptureAccess() && !CGRequestScreenCaptureAccess() {
            permissionError()
            return
        }
        let id = UUID()
        generation = id
        let relay = RelayServer { [weak self] event in
            DispatchQueue.main.async {
                guard let self, self.generation == id else { return }
                self.handle(event)
            }
        }
        server = relay
        relay.start()
    }

    private func permissionError() {
        stop("Разрешите ScreenRelay запись экрана и системного звука в настройках macOS, затем перезапустите приложение.", problem: true)
        needsPermission = true
    }

    func openPrivacy() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    private func handle(_ event: RelayServer.Event) {
        switch event {
        case .ready(let name):
            guard phase == .opening || phase == .waiting else { return }
            computerName = name
            addresses = LocalNetwork.addresses
            phase = .waiting
        case let .pairing(digits, remote):
            code = digits
            peer = remote
            phase = .pairing
            NSApp.requestUserAttention(.informationalRequest)
            NSApp.windows.first(where: { $0.title == "ScreenRelay" })?.deminiaturize(nil)
        case .disconnected(let message): stop(message)
        case .failure(let message): stop(message, problem: true)
        case .rate(let mbps, let frames):
            rate = mbps
            frameRate = frames
        }
    }

    func confirm() {
        guard phase == .pairing, let server else { return }
        phase = .starting
        let id = generation, display = screenID, mode: Sizing = extended ? .fit : sizing
        let monitor = extended ? VirtualDesktop() : nil
        desktop = monitor
        let format = StreamFormat(width: width, fps: fps, audio: sound)
        let stream = ScreenCapture(onPacket: { [weak server] kind, time, data in
            server?.push(kind, time, data)
        }, onError: { [weak self] message in
            DispatchQueue.main.async {
                if self?.generation == id { self?.stop(message, problem: true) }
            }
        })
        capture = stream
        server.approve(code: code, format: format)
        startTask = Task { [weak self] in
            do {
                try Task.checkCancellation()
                let target = try await monitor?.open() ?? display
                try Task.checkCancellation()
                guard self?.generation == id else { return }
                try await stream.start(displayID: target, maxWidth: format.width, fps: format.fps,
                                       audio: format.audio, sizing: mode, virtual: monitor != nil)
                guard let self, self.generation == id else { await stream.stop(); return }
                if let monitor, !monitor.ready { throw VirtualDesktop.Unavailable() }
                self.since = Date()
                self.phase = .live
                self.activity = ProcessInfo.processInfo.beginActivity(
                    options: [.userInitiated, .idleDisplaySleepDisabled], reason: "Трансляция на телевизор")
            } catch {
                guard let self, self.generation == id else { return }
                if !CGPreflightScreenCaptureAccess() { self.permissionError() }
                else { self.stop("Не удалось начать показ. " + error.localizedDescription, problem: true) }
            }
        }
    }

    func stop(_ message: String? = nil, problem: Bool = false) {
        generation = UUID()
        server?.stop()
        server = nil
        startTask?.cancel()
        startTask = nil
        if let capture { Task { await capture.stop() } }
        capture = nil
        let previous = desktop
        desktop = nil
        phase = .idle
        previous?.close()
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        code = ""
        peer = ""
        notice = message
        isProblem = problem
        needsPermission = false
        frameRate = 0
        rate = 0
    }
}
