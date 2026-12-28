import AppKit

@MainActor
final class VirtualDesktop {
    private let owner = SRMonitor()
    var id: CGDirectDisplayID { owner.displayID }
    struct Unavailable: LocalizedError {
        var errorDescription: String? {
            "Не удалось создать отдельный экран 1920×1080. Проверьте настройки дисплеев macOS или выберите другой экран."
        }
    }

    var ready: Bool {
        guard id != 0, CGDisplayIsOnline(id) != 0, CGDisplayIsActive(id) != 0,
              CGDisplayIsInMirrorSet(id) == 0, CGDisplayIsMain(id) == 0 else { return false }
        return CGDisplayBounds(id).size == CGSize(width: 1920, height: 1080)
            && CGDisplayPixelsWide(id) == 1920 && CGDisplayPixelsHigh(id) == 1080
    }

    private func separate(main: CGDirectDisplayID, right: Int32) throws {
        var list = [CGDirectDisplayID](repeating: 0, count: 64)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(64, &list, &count) == .success else { throw Unavailable() }
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success, let config else { throw Unavailable() }
        // macOS may choose the virtual display as a mirror source on first attach.
        for screen in list.prefix(Int(count)) where CGDisplayMirrorsDisplay(screen) == id ||
                (screen == id && CGDisplayMirrorsDisplay(screen) != 0) {
            guard CGConfigureDisplayMirrorOfDisplay(config, screen, 0) == .success else {
                CGCancelDisplayConfiguration(config)
                throw Unavailable()
            }
        }
        guard CGConfigureDisplayOrigin(config, main, 0, 0) == .success,
              CGConfigureDisplayOrigin(config, id, right, 0) == .success else {
            CGCancelDisplayConfiguration(config)
            throw Unavailable()
        }
        guard CGCompleteDisplayConfiguration(config, .forSession) == .success else { throw Unavailable() }
    }

    func open() async throws -> CGDirectDisplayID {
        try Task.checkCancellation()
        let original = CGMainDisplayID()
        let right = Int32(NSScreen.screens.map { $0.frame.maxX }.max() ?? CGDisplayBounds(original).maxX)
        guard autoreleasepool(invoking: { owner.createDisplay() }) else { throw Unavailable() }
        do {
            // WindowServer and the capture service register the new screen asynchronously.
            var stable = 0
            for attempt in 0..<50 {
                try await Task.sleep(nanoseconds: 100_000_000)
                if [1, 10, 25].contains(attempt), CGDisplayIsOnline(id) != 0,
                   CGDisplayIsInMirrorSet(id) != 0 || CGDisplayIsMain(id) != 0 || CGDisplayBounds(id).minX != CGFloat(right) {
                    try separate(main: original, right: right)
                    continue
                }
                stable = ready && CGMainDisplayID() == original ? stable + 1 : 0
                if stable == 3 { return id }
            }
            throw Unavailable()
        } catch {
            close()
            throw error
        }
    }
    func close() { owner.close() }
}
