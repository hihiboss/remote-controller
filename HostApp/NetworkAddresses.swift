import Foundation
import SystemConfiguration

enum NetworkAddresses {
    /// Tailscale assigns addresses from 100.64.0.0/10 on a tunnel interface.
    static func tailscale() -> (address: String, interface: String)? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return nil }
        defer { freeifaddrs(list) }

        for entry in sequence(first: list, next: { $0?.pointee.ifa_next }) {
            guard let interface = entry?.pointee, let address = interface.ifa_addr,
                  address.pointee.sa_family == UInt8(AF_INET),
                  String(cString: interface.ifa_name).hasPrefix("utun")
            else { continue }
            var ip = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
            guard UInt32(bigEndian: ip.s_addr) >> 22 == 0x6440_0000 >> 22 else { continue }
            var text = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            inet_ntop(AF_INET, &ip, &text, socklen_t(text.count))
            return (String(cString: text), String(cString: interface.ifa_name))
        }
        return nil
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
