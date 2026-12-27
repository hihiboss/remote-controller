import AppKit
import CoreImage.CIFilterBuiltins
import CryptoKit
import Observation
import RemoteKit
import ServiceManagement

@MainActor @Observable
final class HostModel {
    private(set) var status = HostServer.Status.stopped
    private(set) var deviceName: String?
    private(set) var pairingLink: URL?
    private(set) var tailscaleAddress: String?
    private(set) var canRecordScreen = false
    private(set) var canControl = false
    private(set) var errorMessage: String?

    var isSharing = UserDefaults.standard.object(forKey: "isSharing") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(isSharing, forKey: "isSharing")
            applySettings()
        }
    }

    var allowsLAN = UserDefaults.standard.bool(forKey: "allowsLAN") {
        didSet {
            UserDefaults.standard.set(allowsLAN, forKey: "allowsLAN")
            applySettings()
        }
    }

    /// Set after the first connection. The QR code then stays hidden until requested.
    private(set) var hasPaired = UserDefaults.standard.bool(forKey: "hasPaired") {
        didSet { UserDefaults.standard.set(hasPaired, forKey: "hasPaired") }
    }

    var opensAtLogin: Bool {
        get {
            access(keyPath: \.opensAtLogin)
            return SMAppService.mainApp.status == .enabled
        }
        set {
            withMutation(keyPath: \.opensAtLogin) {
                do {
                    try newValue ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
                } catch {
                    errorMessage = "로그인 항목을 바꾸지 못했습니다. \(error.localizedDescription)"
                }
            }
        }
    }

    var needsSetup: Bool { !canRecordScreen || !canControl || !hasPaired }

    let updater = Updater()
    @ObservationIgnored private let server = HostServer()
    @ObservationIgnored private var key: Data?
    @ObservationIgnored private var awake: NSObjectProtocol?

    init() {
        server.onStatus = { [weak self] status in
            MainActor.assumeIsolated {
                self?.status = status
                self?.updater.announce()
            }
        }
        server.onDevice = { [weak self] name in
            MainActor.assumeIsolated {
                self?.deviceName = name
                if name != nil { self?.hasPaired = true }
            }
        }
        refresh()
        do {
            key = try PairingKeyStore.load()
        } catch {
            errorMessage = "페어링 키를 읽지 못했습니다. 앱을 다시 열어도 같으면 페어링을 초기화하세요. \(error.localizedDescription)"
        }
        updater.abilities = { [weak self] in self?.abilities() ?? [] }
        updater.pauseSharing = { [server] in await server.stopIfUnused() }
        updater.resumeSharing = { [weak self] in self?.applySettings() }
        applySettings()
    }

    private func abilities() -> Set<String> {
        refresh()
        var abilities: Set<String> = []
        if status == .listening { abilities.insert("listening") }
        if canRecordScreen { abilities.insert("screen") }
        if canControl { abilities.insert("control") }
        // The iPhone only knows this key. Its hash does not give it away.
        if let key { abilities.insert("key-" + SHA256.hash(data: key).prefix(8).map { String(format: "%02x", $0) }.joined()) }
        return abilities
    }

    /// Permissions and addresses change outside the app, so the window refreshes them regularly.
    func refresh() {
        canRecordScreen = CGPreflightScreenCaptureAccess()
        canControl = AXIsProcessTrusted()
        tailscaleAddress = NetworkAddresses.tailscale()?.address
        updatePairingLink()
    }

    func requestScreenRecording() {
        CGRequestScreenCaptureAccess()
        openPrivacySettings("Privacy_ScreenCapture")
    }

    func requestControl() {
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary)
        openPrivacySettings("Privacy_Accessibility")
    }

    func disconnect() {
        server.disconnectDevice()
    }

    /// Every iPhone paired so far loses access.
    func resetPairing() {
        do {
            key = try PairingKeyStore.replace()
            hasPaired = false
            errorMessage = nil
            updatePairingLink()
            applySettings()
        } catch {
            errorMessage = "페어링을 초기화하지 못했습니다. \(error.localizedDescription)"
        }
    }

    func stop(completion: @escaping @Sendable () -> Void) {
        server.stop(completion: completion)
    }

    private func applySettings() {
        if let awake { ProcessInfo.processInfo.endActivity(awake) }
        awake = nil
        guard isSharing, let key else { return server.stop() }
        // A sleeping Mac cannot accept connections.
        awake = ProcessInfo.processInfo.beginActivity(
            options: [.background, .idleSystemSleepDisabled], reason: "Waiting for iPhone"
        )
        server.start(key: key, allowsLAN: allowsLAN)
        updatePairingLink()
    }

    private func updatePairingLink() {
        let hosts = NetworkAddresses.all()
        guard let key, !hosts.isEmpty else { return pairingLink = nil }
        let link = PairingInfo(
            name: NetworkAddresses.computerName(), hosts: hosts, port: RemoteProtocol.defaultPort, key: key
        ).url
        if link != pairingLink { pairingLink = link }
    }

    private func openPrivacySettings(_ pane: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
    }
}

enum QRCode {
    static func image(for text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
              let image = CIContext().createCGImage(output, from: output.extent)
        else { return nil }
        return NSImage(cgImage: image, size: output.extent.size)
    }
}
