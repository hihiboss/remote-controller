import Foundation

public enum RemoteProtocol {
    public static let version = 2
    public static let defaultPort: UInt16 = 47800
    /// Longest text that can be pasted or copied between the devices, in UTF-8 bytes.
    public static let maxClipboardLength = 1024 * 1024
    /// Longest text that is typed key by key, in UTF-8 bytes. Typing blocks everything else on the Mac app.
    public static let maxTypedLength = 16 * 1024
    /// JSON may need up to six bytes for one character.
    public static let maxClientMessageLength = 6 * maxClipboardLength + 1024
    public static let maxHostMessageLength = 16 * 1024 * 1024
}

public struct KeyModifiers: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }

    public static let command = KeyModifiers(rawValue: 1 << 0)
    public static let option = KeyModifiers(rawValue: 1 << 1)
    public static let control = KeyModifiers(rawValue: 1 << 2)
    public static let shift = KeyModifiers(rawValue: 1 << 3)
}

public enum PointerButton: String, Codable, Sendable {
    case left, right
}

/// iPhone → Mac
public enum ClientMessage: Codable, Equatable, Sendable {
    /// Sent only on the connection that won the address race. The Mac starts a session when it arrives.
    case hello(version: Int, deviceName: String)
    case ping
    case frameReceived(id: UInt32)
    case requestKeyframe
    /// Distance in Mac display points.
    case movePointer(dx: Double, dy: Double)
    /// Position in the display, from (0, 0) at the top left to (1, 1).
    case placePointer(x: Double, y: Double)
    case button(PointerButton, isDown: Bool, modifiers: KeyModifiers)
    case scroll(dx: Double, dy: Double)
    case text(String)
    case key(code: UInt16, modifiers: KeyModifiers)
    /// Puts the text on the Mac clipboard and pastes it into the active app.
    case paste(String)
    /// Copies the selection on the Mac. The Mac answers with `HostMessage.clipboard`.
    case copySelection
    case setAudio(isOn: Bool)
}

public enum HostIssue: String, Codable, Sendable {
    case versionMismatch
    case screenRecordingPermission
    case accessibilityPermission
    case noDisplay
    /// Another device has taken over. The iPhone must not reconnect by itself.
    case replaced
}

/// Mac → iPhone. Video frames use the binary `VideoFrame` format instead.
public enum HostMessage: Codable, Equatable, Sendable {
    /// `hosts` lets the iPhone refresh saved addresses, for example after Tailscale was set up.
    case welcome(macName: String, hosts: [String])
    /// Size of the shared display in points.
    case display(width: Double, height: Double)
    /// `nil` clears a previously reported issue.
    case issue(HostIssue?)
    case pong
    /// Answer to `copySelection`. `nil` when there is no text to hand over.
    case clipboard(String?)
}
