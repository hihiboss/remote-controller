import Foundation
import RemoteKit

/// Keeps the pairing key in a file that only this user can read.
///
/// Without a certificate from Apple, the keychain takes every version for another app. It would block
/// the app after each update with a dialog that can only be answered in front of the Mac.
/// `HostServer` accepts no connections from this Mac, because other programs of the user can read the file.
enum PairingKeyStore {
    private static var file: URL {
        #if DEBUG
        // Scripts/test-update.sh must not touch the key of the installed app.
        if let test = UserDefaults.standard.string(forKey: "pairingKeyFile") { return URL(filePath: test) }
        #endif
        return URL.applicationSupportDirectory.appending(path: "Remote Controller Host/pairing-key")
    }

    /// Creates a key only when there is none. Replacing one that cannot be read would lock out the iPhone.
    static func load() throws -> Data {
        let manager = FileManager.default
        guard manager.fileExists(atPath: file.path) else { return try replace() }
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        let key = try Data(contentsOf: file)
        guard key.count == SecureTransport.keyLength else { throw CocoaError(.fileReadCorruptFile) }
        return key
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
