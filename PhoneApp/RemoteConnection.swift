import Foundation
import Network
import RemoteKit
import UIKit

/// One attempt to reach a Mac. Tries all addresses at once and keeps the first that answers.
/// Runs on the main queue.
@MainActor
final class RemoteConnection {
    enum Failure {
        case unreachable
        /// The Mac is on, but no app accepts connections there.
        case refused
        /// The Mac answered but does not accept the saved key.
        case keyRejected
        case closed
    }

    var onConnect: (() -> Void)?
    var onMessage: ((HostMessage) -> Void)?
    var onFrame: ((VideoFrame) -> Void)?
    var onAudio: ((Data) -> Void)?
    var onLatency: ((TimeInterval) -> Void)?
    var onFailure: ((Failure) -> Void)?

    private var candidates: [MessageChannel] = []
    private var channel: MessageChannel?
    private var keyWasRejected = false
    private var wasRefused = false
    private var timer: Timer?
    private var pingSentAt: Date?

    init(pairing: PairingInfo) {
        candidates = pairing.hosts.map { host in
            let connection = NWConnection(
                host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: pairing.port)!,
                using: SecureTransport.parameters(key: pairing.key)
            )
            return MessageChannel(
                connection: connection, queue: .main, maxMessageLength: RemoteProtocol.maxHostMessageLength
            )
        }
    }

    func start() {
        for candidate in candidates {
            candidate.onReady = { [weak self, weak candidate] in
                MainActor.assumeIsolated {
                    guard let candidate else { return }
                    self?.select(candidate)
                }
            }
            candidate.onClose = { [weak self, weak candidate] error in
                MainActor.assumeIsolated {
                    guard let candidate else { return }
                    self?.candidateFailed(candidate, error)
                }
            }
            candidate.start()
        }
        timer = .scheduledTimer(withTimeInterval: 9, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.fail(self.wasRefused ? .refused : .unreachable)
            }
        }
    }

    func send(_ message: ClientMessage) {
        channel?.send(message)
    }

    func cancel() {
        onConnect = nil
        onMessage = nil
        onFrame = nil
        onAudio = nil
        onLatency = nil
        onFailure = nil
        timer?.invalidate()
        candidates.forEach { $0.close() }
        candidates = []
        channel?.close()
        channel = nil
    }

    private func select(_ winner: MessageChannel) {
        guard channel == nil else { return }
        channel = winner
        let losers = candidates.filter { $0 !== winner }
        candidates = []
        losers.forEach { $0.close() }

        winner.onControl = { [weak self] data in
            MainActor.assumeIsolated {
                guard let message = try? JSONDecoder().decode(HostMessage.self, from: data) else { return }
                if message == .pong { self?.didReceivePong() }
                self?.onMessage?(message)
            }
        }
        winner.onVideo = { [weak self, weak winner] frame in
            MainActor.assumeIsolated {
                winner?.send(ClientMessage.frameReceived(id: frame.id))
                self?.onFrame?(frame)
            }
        }
        winner.onAudio = { [weak self] packet in
            MainActor.assumeIsolated { self?.onAudio?(packet) }
        }
        winner.onClose = { [weak self] _ in
            MainActor.assumeIsolated { self?.fail(.closed) }
        }
        winner.send(ClientMessage.hello(version: RemoteProtocol.version, deviceName: UIDevice.current.name))

        timer?.invalidate()
        timer = .scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkLiveness() }
        }
        onConnect?()
    }

    private func candidateFailed(_ candidate: MessageChannel, _ error: NWError?) {
        // A connection that breaks during the handshake also reports a TLS error. That is worth a retry.
        if case .tls(let status) = error,
           ![errSSLClosedAbort, errSSLClosedGraceful, errSSLClosedNoNotify].contains(status) {
            keyWasRejected = true
        }
        if case .posix(.ECONNREFUSED) = error { wasRefused = true }
        candidates.removeAll { $0 === candidate }
        if candidates.isEmpty, channel == nil {
            fail(keyWasRejected ? .keyRejected : wasRefused ? .refused : .unreachable)
        }
    }

    private func checkLiveness() {
        guard let channel else { return }
        if Date().timeIntervalSince(channel.lastReceived) > 5 { return fail(.closed) }
        if pingSentAt == nil { pingSentAt = Date() }
        channel.send(ClientMessage.ping)
    }

    private func didReceivePong() {
        guard let pingSentAt else { return }
        self.pingSentAt = nil
        onLatency?(Date().timeIntervalSince(pingSentAt))
    }

    private func fail(_ failure: Failure) {
        let handler = onFailure
        cancel()
        handler?(failure)
    }
}
