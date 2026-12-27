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
    /// Contains the files of the release.
    let folder: URL

    /// Keeps no cookies, which would let GitHub recognize the device.
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        return URLSession(configuration: configuration)
    }()

    /// Takes the page of a release, such as https://github.com/OWNER/REPO/releases/tag/v2.1.0.
    init(page: URL) throws {
        let tag = page.lastPathComponent
        guard let version = AppVersion(tag) else { throw URLError(.badServerResponse) }
        self.version = version
        folder = page.deletingLastPathComponent().deletingLastPathComponent().appending(path: "download/\(tag)")
    }

    public static func latest() async throws -> Release {
        #if DEBUG
        // Scripts/test-update.sh uses a folder in place of GitHub.
        if let test = UserDefaults.standard.string(forKey: "releasePage").flatMap(URL.init(string:)) {
            return try Release(page: test)
        }
        #endif
        // GitHub redirects this address to the page of the newest release. Its API would name the version as well,
        // but it only answers 60 requests an hour for everyone behind the same router.
        var request = URLRequest(
            url: URL(string: "https://github.com/hihiboss/remote-controller/releases/latest")!,
            cachePolicy: .reloadIgnoringLocalCacheData
        )
        request.httpMethod = "HEAD"
        let (body, response) = try await session.bytes(for: request)
        body.task.cancel()
        guard (response as? HTTPURLResponse)?.statusCode == 200, let page = response.url
        else { throw URLError(.badServerResponse) }
        return try Release(page: page)
    }

    /// The content is not checked yet and must not fill the memory.
    public func download(_ name: String, limit: Int) async throws -> Data {
        let (bytes, response) = try await Self.session.bytes(from: folder.appending(path: name))
        if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 { throw URLError(.badServerResponse) }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        return data
    }
}
