import Foundation

/// A version such as 2.1.0. The first number is `RemoteProtocol.version`,
/// so apps that share it can connect to each other.
public struct AppVersion: Comparable, CustomStringConvertible, Sendable {
    public let major: Int
    public let minor: Int
    public let patch: Int

    /// Reads `2.1.0` as well as the tag `v2.1.0`.
    public init?(_ text: String) {
        guard let match = text.wholeMatch(of: #/v?(\d+)\.(\d+)\.(\d+)/#),
              let major = Int(match.1), let minor = Int(match.2), let patch = Int(match.3)
        else { return nil }
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    public init?(bundle: Bundle) {
        guard let text = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String else { return nil }
        self.init(text)
    }

    public var description: String { "\(major).\(minor).\(patch)" }

    public static func < (a: AppVersion, b: AppVersion) -> Bool {
        (a.major, a.minor, a.patch) < (b.major, b.minor, b.patch)
    }
}

/// The newest release on GitHub.
public struct Release: Sendable {
    public let version: AppVersion
    private let files: [String: URL]

    init(json: Data) throws {
        struct Response: Decodable {
            struct Asset: Decodable {
                let name: String
                let browserDownloadUrl: URL
            }
            let tagName: String
            let assets: [Asset]
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let response = try decoder.decode(Response.self, from: json)
        guard let version = AppVersion(response.tagName) else { throw CocoaError(.coderReadCorrupt) }
        self.version = version
        files = response.assets.reduce(into: [:]) { $0[$1.name] = $1.browserDownloadUrl }
    }

    public static func latest() async throws -> Release {
        var feed = URL(string: "https://api.github.com/repos/hihiboss/remote-controller/releases/latest")!
        #if DEBUG
        // Scripts/test-update.sh puts a file in place of GitHub.
        if let test = UserDefaults.standard.string(forKey: "releaseFeed").flatMap(URL.init(string:)) { feed = test }
        #endif
        return try await Release(json: load(feed, limit: 1_000_000))
    }

    public func download(_ name: String, limit: Int) async throws -> Data {
        guard let url = files[name] else { throw URLError(.fileDoesNotExist) }
        return try await Self.load(url, limit: limit)
    }

    /// The content is not checked yet and must not fill the memory.
    private static func load(_ url: URL, limit: Int) async throws -> Data {
        let (bytes, response) = try await URLSession.shared.bytes(from: url)
        if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 { throw URLError(.badServerResponse) }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        return data
    }
}
