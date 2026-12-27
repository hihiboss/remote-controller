import Foundation
import RemoteKit

/// Keeps the pairing key in a file that only this user can read.
///
/// Without a certificate from Apple, the keychain takes every version for another app. It would block
/// the app after each update with a dialog that can only be answered in front of the Mac.
/// `HostServer` accepts no connections from this Mac, because other programs of the user can read the file.
enum PairingKeyStore {
    private static var file: URL {
        URL.applicationSupportDirectory.appending(path: "Remote Controller Host/pairing-key")
    }

    static func load() throws -> Data {
        if let key = try? Data(contentsOf: file), key.count == SecureTransport.keyLength { return key }
        return try replace()
    }

    static func replace() throws -> Data {
        let key = SecureTransport.makeKey()
        let manager = FileManager.default
        try manager.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try? manager.removeItem(at: file)
        guard manager.createFile(atPath: file.path, contents: key, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return key
    }
}
