import AppKit
@main struct VirtualTests {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let main = CGMainDisplayID()
        let monitor = VirtualDesktop()
        let id = try await monitor.open()
        print("Created", id, CGDisplayBounds(id), "extended", monitor.ready)
        precondition(main == CGMainDisplayID() && main != id && monitor.ready)
        fflush(stdout)
        monitor.close()
        monitor.close()
        func online() -> [CGDirectDisplayID] {
            var ids = [CGDirectDisplayID](repeating: 0, count: 16)
            var n: UInt32 = 0
            CGGetOnlineDisplayList(16, &ids, &n)
            return Array(ids.prefix(Int(n)))
        }
        for _ in 0..<50 {
            if !online().contains(id) { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        print("Original", main, "current", CGMainDisplayID(), "online", online(), "isOnline", CGDisplayIsOnline(id))
        guard !online().contains(id), main == CGMainDisplayID() else { fflush(stdout); exit(1) }
        print("Removed", id)
    }
}
