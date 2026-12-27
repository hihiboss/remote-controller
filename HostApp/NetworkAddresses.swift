import Foundation
import Network
import SystemConfiguration

enum NetworkAddresses {
    private static func interfaces() -> [(name: String, address: IPv4Address)] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return [] }
        defer { freeifaddrs(list) }
        return sequence(first: list, next: { $0?.pointee.ifa_next }).compactMap { entry in
            guard let interface = entry?.pointee, let address = interface.ifa_addr,
                  address.pointee.sa_family == UInt8(AF_INET)
            else { return nil }
            let ip = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
            return IPv4Address(withUnsafeBytes(of: ip) { Data($0) }).map { (String(cString: interface.ifa_name), $0) }
        }
    }

    /// Tailscale assigns addresses from 100.64.0.0/10 on a tunnel interface.
    static func tailscale() -> (address: String, interface: String)? {
        interfaces()
            .first { $0.name.hasPrefix("utun") && $0.address.rawValue[0] == 100 && $0.address.rawValue[1] >> 6 == 1 }
            .map { ("\($0.address)", $0.name) }
    }

    /// Whether a connection comes from another device. The server only uses IPv4.
    static func isOtherDevice(_ endpoint: NWEndpoint) -> Bool {
        guard case .hostPort(.ipv4(let address), _) = endpoint else { return false }
        let own = interfaces()
        // `isLoopback` only knows 127.0.0.1.
        return !own.isEmpty && address.rawValue[0] != 127 && !own.contains { $0.address.rawValue == address.rawValue }
    }

    static func localHostName() -> String? {
        (SCDynamicStoreCopyLocalHostName(nil) as String?).map { $0 + ".local" }
    }

    /// Every address the iPhone should try, in the order shown to the user.
    static func all() -> [String] {
        [tailscale()?.address, localHostName()].compactMap { $0 }
    }

    static func computerName() -> String {
        Host.current().localizedName ?? "Mac"
    }
}
