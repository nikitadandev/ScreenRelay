import Foundation
import Network
import SystemConfiguration

/// Directly attached Wi-Fi, Ethernet and bridged LANs. No VPN, loopback or default route.
enum LocalNetwork {
    struct Subnet {
        let address: Data
        let mask: Data
        let name: String

        func contains(_ other: Data) -> Bool {
            guard address.count == other.count, mask.count == other.count,
                  mask.contains(where: { $0 != 0 }) else { return false }
            return zip(zip(address, other), mask).allSatisfy { pair, m in
                (pair.0 & m) == (pair.1 & m)
            }
        }
    }

    private static func bytes(_ ptr: UnsafeMutablePointer<sockaddr>) -> Data? {
        switch Int32(ptr.pointee.sa_family) {
        case AF_INET:
            var addr = UnsafeRawPointer(ptr).load(as: sockaddr_in.self).sin_addr
            return withUnsafeBytes(of: &addr) { Data($0) }
        case AF_INET6:
            var addr = UnsafeRawPointer(ptr).load(as: sockaddr_in6.self).sin6_addr
            return withUnsafeBytes(of: &addr) { Data($0) }
        default: return nil
        }
    }

    static var subnets: [Subnet] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let head = list else { return [] }
        defer { freeifaddrs(head) }
        var result = [Subnet]()
        var item: UnsafeMutablePointer<ifaddrs>? = head
        while let current = item {
            let interface = current.pointee
            item = interface.ifa_next
            let name = String(cString: interface.ifa_name)
            let flags = Int32(bitPattern: interface.ifa_flags)
            guard (name.hasPrefix("en") || name.hasPrefix("bridge")),
                  flags & IFF_UP != 0, flags & (IFF_LOOPBACK | IFF_POINTOPOINT) == 0,
                  let a = interface.ifa_addr, let m = interface.ifa_netmask,
                  let addr = bytes(a), let mask = bytes(m) else { continue }
            result.append(Subnet(address: addr, mask: mask, name: name))
        }
        return result
    }

    static var addresses: [String] {
        subnets.filter { $0.address.count == 4 }
            .sorted { ($0.address.first == 169 ? 1 : 0, $0.name) < ($1.address.first == 169 ? 1 : 0, $1.name) }
            .map { $0.address.map(String.init).joined(separator: ".") }
    }

    static var computerName: String {
        var name = SCDynamicStoreCopyComputerName(nil, nil) as String? ?? "Mac"
        while name.utf8.count > 58 { name.removeLast() }
        return name.isEmpty ? "Mac" : name
    }

    static func allowed(_ endpoint: NWEndpoint) -> Bool {
        guard case let .hostPort(host, _) = endpoint else { return false }
        let bytes: Data
        switch host {
        case .ipv4(let a): bytes = a.rawValue
        case .ipv6(let a): bytes = a.asIPv4?.rawValue ?? a.rawValue
        default: return false
        }
        #if RELAY_TEST
        return bytes == Data([127, 0, 0, 1]) || bytes == IPv6Address.loopback.rawValue
        #else
        return subnets.contains { $0.contains(bytes) }
        #endif
    }

    static func listener(port: NWEndpoint.Port) throws -> NWListener {
        let options = NWProtocolTCP.Options()
        options.noDelay = true
        options.enableKeepalive = true
        options.keepaliveIdle = 5
        options.keepaliveCount = 3
        options.keepaliveInterval = 2
        options.connectionDropTime = 10
        let params = NWParameters(tls: nil, tcp: options)
        params.allowLocalEndpointReuse = true
        #if RELAY_TEST
        params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: port)
        return try NWListener(using: params)
        #else
        params.prohibitedInterfaceTypes = [.cellular, .loopback, .other]
        return try NWListener(using: params, on: port)
        #endif
    }
}
