import AppKit
import RemoteKit

enum Clipboard {
    /// Password managers mark secrets with this type (nspasteboard.org).
    private static let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")

    static func write(_ text: String, to pasteboard: NSPasteboard = .general) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    /// Text that may be handed to the iPhone.
    static func text(from pasteboard: NSPasteboard = .general) -> String? {
        let version = pasteboard.changeCount
        guard pasteboard.types?.contains(concealed) != true,
              let text = pasteboard.string(forType: .string),
              !text.isEmpty, text.utf8.count <= RemoteProtocol.maxClipboardLength,
              // Otherwise the text may be newer than the check for passwords.
              pasteboard.changeCount == version
        else { return nil }
        return text
    }

    /// The clipboard of a locked Mac must not be readable without its password.
    static var isMacLocked: Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return true }
        return session["CGSSessionScreenIsLocked"] as? Bool ?? false
    }
}
