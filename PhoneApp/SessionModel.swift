import CoreGraphics
import Foundation
import Observation
import RemoteKit
import UIKit

@MainActor @Observable
final class SessionModel {
    enum Phase: Equatable {
        case connecting
        case connected
        case reconnecting
        case keyRejected
        case replaced
    }

    enum PointerMode: String {
        case trackpad, direct
    }

    private(set) var phase = Phase.connecting
    /// The last attempt found the Mac, but its app was not running or not sharing.
    private(set) var isRefused = false
    private(set) var issue: HostIssue?
    private(set) var displaySize = CGSize(width: 1920, height: 1080)
    private(set) var hasPicture = false
    /// Round trip to the Mac in milliseconds, smoothed. Set only while it is long enough to be noticeable.
    private(set) var slowLatency: Int?
    /// Short message that disappears by itself.
    private(set) var notice: String?
    /// Modifier keys that apply to the next key press or click.
    var modifiers: KeyModifiers = [] {
        didSet { if !modifiers.isEmpty { endComposition?() } }
    }
    var pointerMode = PointerMode(rawValue: UserDefaults.standard.string(forKey: "pointerMode") ?? "") ?? .trackpad {
        didSet { UserDefaults.standard.set(pointerMode.rawValue, forKey: "pointerMode") }
    }
    var playsSound = false {
        didSet {
            guard playsSound != oldValue else { return }
            if !playsSound { player?.stop() }
            player = playsSound ? AudioPlayer() : nil
            send(.setAudio(isOn: playsSound))
        }
    }

    @ObservationIgnored weak var windowScene: UIWindowScene?
    @ObservationIgnored var onFrame: ((VideoFrame) -> Bool)?
    /// Makes the iPhone keyboard forget the syllable it is composing. The Hangul keyboard replaces the
    /// previous syllable while typing, which would delete the wrong text once the Mac's cursor has moved.
    @ObservationIgnored var endComposition: (() -> Void)?
    @ObservationIgnored private let macID: SavedMac.ID
    @ObservationIgnored private let store: MacStore
    @ObservationIgnored private var connection: RemoteConnection?
    @ObservationIgnored private var retry: Task<Void, Never>?
    @ObservationIgnored private var player: AudioPlayer?
    @ObservationIgnored private var noticeTimer: Task<Void, Never>?
    @ObservationIgnored private var averageLatency: TimeInterval?
    /// The Mac may only fill the iPhone clipboard as an answer to a recent request.
    @ObservationIgnored private var copyRequest: Date?

    init(mac: SavedMac, store: MacStore) {
        macID = mac.id
        self.store = store
    }

    func connect() {
        guard connection == nil, phase != .keyRejected,
              let pairing = store.macs.first(where: { $0.id == macID })?.pairing
        else { return }
        retry?.cancel()

        let connection = RemoteConnection(pairing: pairing)
        self.connection = connection
        connection.onConnect = { [weak self] in
            guard let self else { return }
            phase = .connected
            isRefused = false
            if playsSound { send(.setAudio(isOn: true)) }
        }
        connection.onMessage = { [weak self] in self?.receive($0) }
        connection.onAudio = { [weak self] in self?.player?.play($0) }
        connection.onLatency = { [weak self] in self?.updateLatency($0) }
        connection.onFrame = { [weak self] frame in
            if self?.onFrame?(frame) == true { self?.hasPicture = true }
        }
        connection.onFailure = { [weak self] failure in self?.connectionFailed(failure) }
        connection.start()
    }

    func disconnect() {
        retry?.cancel()
        connection?.cancel()
        connection = nil
        modifiers = []
        copyRequest = nil
        hasPicture = false
        updateLatency(nil)
        if phase == .connected { phase = .reconnecting }
    }

    private func updateLatency(_ value: TimeInterval?) {
        averageLatency = value.map { ((averageLatency ?? $0) * 2 + $0) / 3 }
        let milliseconds = averageLatency.map { Int(($0 * 1000).rounded()) }
        slowLatency = milliseconds.flatMap { $0 >= 200 ? $0 : nil }
    }

    func send(_ message: ClientMessage) {
        connection?.send(message)
    }

    func rotateScreen() {
        guard let windowScene else { return }
        let isLandscape = windowScene.effectiveGeometry.interfaceOrientation.isLandscape
        let orientation: UIInterfaceOrientationMask = isLandscape ? .portrait : .landscape
        windowScene.requestGeometryUpdate(.iOS(interfaceOrientations: orientation)) { [weak self] _ in
            self?.show("화면을 회전할 수 없습니다.")
        }
    }

    /// Text goes out as finished characters. With a modifier it becomes a shortcut.
    func type(_ text: String) {
        if !modifiers.isEmpty, text.count == 1, let key = KeyMap.key(for: text.first!) {
            press(key.code, extra: key.shift ? .shift : [])
        } else if text.utf8.count > RemoteProtocol.maxTypedLength {
            paste(text)
            modifiers = []
        } else {
            send(.text(text))
            modifiers = []
        }
    }

    func press(_ code: UInt16, extra: KeyModifiers = []) {
        endComposition?()
        send(.key(code: code, modifiers: modifiers.union(extra)))
        modifiers = []
    }

    /// Presses exactly these keys, whatever is selected in the toolbar.
    func shortcut(_ code: UInt16, _ modifiers: KeyModifiers) {
        self.modifiers = []
        press(code, extra: modifiers)
    }

    /// Also called by the Hangul keyboard in the middle of a syllable, so the composition continues.
    func deleteBackward() {
        send(.key(code: KeyCode.delete, modifiers: modifiers))
        modifiers = []
    }

    func click(_ button: PointerButton) {
        setButton(button, isDown: true)
        setButton(button, isDown: false)
    }

    func setButton(_ button: PointerButton, isDown: Bool) {
        endComposition?()
        send(.button(button, isDown: isDown, modifiers: modifiers))
        if !isDown { modifiers = [] }
    }

    /// Pastes the text on the Mac, so that line breaks do not act as Return.
    /// Returns `false` when the text is too long.
    @discardableResult
    func paste(_ text: String, pressesReturn: Bool = false) -> Bool {
        guard text.utf8.count <= RemoteProtocol.maxClipboardLength else {
            show("텍스트가 너무 깁니다. 1MB까지 보낼 수 있습니다.")
            return false
        }
        endComposition?()
        send(.paste(text))
        if pressesReturn {
            Task {
                // Some apps insert pasted text with a short delay.
                try? await Task.sleep(for: .milliseconds(200))
                send(.key(code: KeyCode.returnKey, modifiers: []))
            }
        }
        return true
    }

    func pasteFromPhone() {
        guard let text = UIPasteboard.general.string, !text.isEmpty else {
            return show("iPhone 클립보드에 텍스트가 없습니다.")
        }
        paste(text)
    }

    func copyFromMac() {
        endComposition?()
        guard phase == .connected else { return }
        copyRequest = Date()
        send(.copySelection)
    }

    private func show(_ text: String) {
        notice = text
        noticeTimer?.cancel()
        noticeTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { self?.notice = nil }
        }
    }

    private func receive(_ message: HostMessage) {
        switch message {
        case .welcome(let name, let hosts):
            store.update(macID, name: name, hosts: hosts)
        case .display(let width, let height):
            let sizes = 1.0...100_000
            if sizes.contains(width), sizes.contains(height) { displaySize = CGSize(width: width, height: height) }
        case .issue(.replaced?):
            disconnect()
            phase = .replaced
        case .issue(let issue):
            self.issue = issue
        case .pong:
            break
        case .clipboard(let text):
            guard let copyRequest, Date().timeIntervalSince(copyRequest) < 10 else { break }
            self.copyRequest = nil
            guard let text, text.utf8.count <= RemoteProtocol.maxClipboardLength else {
                return show("가져올 텍스트가 없습니다. 맥이 잠겨 있으면 가져올 수 없습니다.")
            }
            UIPasteboard.general.string = text
            let preview = text.prefix(40).replacingOccurrences(of: "\n", with: " ")
            show("iPhone에 복사했습니다: \(preview)\(text.count > 40 ? "…" : "")")
        }
    }

    private func connectionFailed(_ failure: RemoteConnection.Failure) {
        connection = nil
        issue = nil
        modifiers = []
        copyRequest = nil
        hasPicture = false
        updateLatency(nil)
        isRefused = failure == .refused
        guard failure != .keyRejected else {
            phase = .keyRejected
            return
        }
        if phase == .connected { phase = .reconnecting }
        retry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(failure == .closed ? 0.5 : 2))
            guard !Task.isCancelled else { return }
            self?.connect()
        }
    }
}
