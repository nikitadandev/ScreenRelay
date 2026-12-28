// Build with -D RELAY_TEST to only listen on loopback. No access to SCStream.
#if RELAY_TEST
import Foundation

@main
struct Integration {
    static func main() throws {
        let local = LocalNetwork.Subnet(address: Data([192,168,10,7]), mask: Data([255,255,255,0]), name: "test")
        precondition(local.contains(Data([192,168,10,92])))
        precondition(!local.contains(Data([192,168,11,7])))
        precondition(!local.contains(Data([192,168,10])))
        let v6 = LocalNetwork.Subnet(address: Data([0xfd] + Array(repeating: 0, count: 15)),
                                     mask: Data(Array(repeating: 255, count: 8) + Array(repeating: 0, count: 8)), name: "test")
        precondition(v6.contains(Data([0xfd] + Array(repeating: 0, count: 14) + [2])))
        precondition(!v6.contains(Data([0xfe] + Array(repeating: 0, count: 15))))

        let bytes = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
        let ready = DispatchSemaphore(value: 0)
        let paired = DispatchSemaphore(value: 0)
        var code = ""
        let server = RelayServer { event in
            switch event {
            case .ready: ready.signal()
            case .pairing(let digits, _):
                code = digits
                paired.signal()
            case .failure(let message), .disconnected(let message):
                fputs(message + "\n", stderr)
                exit(2)
            default: break
            }
        }
        server.start()
        guard ready.wait(timeout: .now() + 10) == .success else { exit(3) }
        print("ready")
        fflush(stdout)
        guard paired.wait(timeout: .now() + 12) == .success else { exit(4) }
        print(code)
        fflush(stdout)
        let format = StreamFormat(width: 1280, fps: 30, audio: true)
        server.push(3, 0, Data([1, 2, 3, 4]))  // Must never arrive before approval.
        server.approve(code: code, format: format)
        var offset = 0
        var time: UInt64 = 0
        while offset < bytes.count {
            let type = bytes[offset]
            let count = bytes[(offset+1)..<(offset+5)].reduce(0) { ($0 << 8) | Int($1) }
            offset += 5
            server.push(type, time, bytes.subdata(in: offset..<(offset+count)))
            offset += count
            if type == 3 { time += 10000; usleep(10000) }
        }
        usleep(350000)
        server.stop()
        usleep(150000)
    }
}
#endif
