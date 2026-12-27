import Foundation

/// Everything the iPhone needs to reach one Mac. The Mac shows it as a QR code.
public struct PairingInfo: Codable, Equatable, Sendable {
    public static let scheme = "remotecontroller"

    public var name: String
    public var hosts: [String]
    public var port: UInt16
    public var key: Data

    public init(name: String, hosts: [String], port: UInt16, key: Data) {
        self.name = name
        self.hosts = hosts
        self.port = port
        self.key = key
    }

    public var url: URL {
        var components = URLComponents()
        components.scheme = Self.scheme
        components.host = "pair"
        components.queryItems = [URLQueryItem(name: "name", value: name)]
            + hosts.map { URLQueryItem(name: "host", value: $0) }
            + [
                URLQueryItem(name: "port", value: String(port)),
                URLQueryItem(name: "key", value: key.base64URLEncodedString()),
            ]
        return components.url!
    }

    public init?(url: URL) {
        guard url.scheme == Self.scheme, url.host() == "pair",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        else { return nil }

        func values(_ name: String) -> [String] {
            items.filter { $0.name == name }.compactMap(\.value).filter { !$0.isEmpty }
        }

        let hosts = values("host")
        guard let name = values("name").first,
              Self.accepts(name: name, hosts: hosts),
              let port = values("port").first.flatMap(UInt16.init), port > 0,
              let key = values("key").first.flatMap(Data.init(base64URLEncoded:)),
              key.count == SecureTransport.keyLength
        else { return nil }
        self.init(name: name, hosts: hosts, port: port, key: key)
    }

    /// Limits for values from another device. The iPhone tries all hosts at once.
    public static func accepts(name: String, hosts: [String]) -> Bool {
        name.utf8.count <= 256 && (1...8).contains(hosts.count) && hosts.allSatisfy { (1...255).contains($0.utf8.count) }
    }
}

extension Data {
    func base64URLEncodedString() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    init?(base64URLEncoded string: String) {
        var base64 = string
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        self.init(base64Encoded: base64)
    }
}
