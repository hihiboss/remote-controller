import Foundation
import Network
import os
import RemoteKit

/// Accepts paired iPhones and keeps at most one session.
final class HostServer: @unchecked Sendable {
    enum Status: Equatable {
        case stopped
        case needsTailscale
        case listening
        case failed(String)
    }

    /// Both callbacks run on the main queue.
    var onStatus: ((Status) -> Void)?
    var onDevice: ((String?) -> Void)?

    private enum Binding: Equatable {
        case interface(NWInterface)
        case allInterfaces
    }

    private static let maxPendingChannels = 8
    private let log = Logger(subsystem: "com.junhuikim.remotecontroller.host", category: "server")
    private let queue = DispatchQueue(label: "remote-controller.server", qos: .userInteractive)
    private var key: Data?
    private var allowsLAN = false
    private var listener: NWListener?
    private var binding: Binding?
    private let pathMonitor = NWPathMonitor()
    private var timer: DispatchSourceTimer?
    /// Connections that passed TLS but have not sent `hello` yet.
    private var pending: [MessageChannel] = []
    private var session: HostSession?

    init() {
        // Tailscale may start, stop or move to another interface at any time.
        pathMonitor.pathUpdateHandler = { [weak self] _ in self?.updateListener() }
        pathMonitor.start(queue: queue)
    }

    func start(key: Data, allowsLAN: Bool) {
        queue.async {
            // Connections stay open when their listener closes.
            if self.key != key || self.allowsLAN && !allowsLAN { self.dropConnections() }
            self.key = key
            self.allowsLAN = allowsLAN
            self.closeListener()
            self.updateListener()

            guard self.timer == nil else { return }
            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            timer.schedule(deadline: .now() + 3, repeating: 3)
            timer.setEventHandler { [weak self] in
                // Also retries after a listener failure.
                self?.updateListener()
                self?.dropSilentConnections()
            }
            timer.resume()
            self.timer = timer
        }
    }

    func stop(completion: (@Sendable () -> Void)? = nil) {
        queue.async {
            self.shutDown()
            completion?()
        }
    }

    /// Returns `false` and continues if an iPhone is connected.
    func stopIfUnused() async -> Bool {
        await withCheckedContinuation { result in
            queue.async {
                let isUnused = self.session == nil
                if isUnused { self.shutDown() }
                result.resume(returning: isUnused)
            }
        }
    }

    private func shutDown() {
        timer?.cancel()
        timer = nil
        key = nil
        closeListener()
        dropConnections()
        report(.stopped)
    }

    func disconnectDevice() {
        queue.async { self.endSession() }
    }

    // MARK: Listener

    private func updateListener() {
        guard let key else { return }
        let wanted: Binding? = allowsLAN ? .allInterfaces : tailscaleInterface().map(Binding.interface)
        guard let wanted else {
            closeListener()
            return report(.needsTailscale)
        }
        guard listener == nil || binding != wanted else { return }
        closeListener()

        let parameters = SecureTransport.parameters(key: key)
        parameters.allowLocalEndpointReuse = true
        // Home routers hide IPv4 devices from the internet, but IPv6 addresses can be public.
        (parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
        let port = NWEndpoint.Port(rawValue: RemoteProtocol.defaultPort)!
        do {
            // Requiring the Tailscale address instead of its interface makes every accepted
            // connection fail with EADDRINUSE on macOS 26.
            if case .interface(let interface) = wanted { parameters.requiredInterface = interface }
            let listener = try NWListener(using: parameters, on: port)
            listener.newConnectionHandler = { [weak self, weak listener] connection in
                guard let self, let listener, self.listener === listener else { return connection.cancel() }
                self.accept(connection)
            }
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                guard let self, let listener, self.listener === listener else { return }
                switch state {
                case .ready:
                    self.report(.listening)
                case .failed(let error), .waiting(let error):
                    self.log.error("Listener failed: \(error, privacy: .public)")
                    self.closeListener()
                    self.report(.failed(error.localizedDescription))
                default:
                    break
                }
            }
            self.listener = listener
            binding = wanted
            listener.start(queue: queue)
        } catch {
            report(.failed(error.localizedDescription))
        }
    }

    private func closeListener() {
        listener?.cancel()
        listener = nil
        binding = nil
    }

    private func tailscaleInterface() -> NWInterface? {
        guard let name = NetworkAddresses.tailscale()?.interface else { return nil }
        return pathMonitor.currentPath.availableInterfaces.first { $0.name == name }
    }

    private func report(_ status: Status) {
        DispatchQueue.main.async { self.onStatus?(status) }
    }

    // MARK: Connections

    private func accept(_ connection: NWConnection) {
        // Other programs of this user can read the pairing key. They must not see and control the Mac
        // with the permissions of this app.
        guard NetworkAddresses.isOtherDevice(connection.endpoint) else { return connection.cancel() }
        // The iPhone finishes its handshake at once. Connections that only wait must not keep it out.
        if pending.count >= Self.maxPendingChannels { pending[0].close() }
        let channel = MessageChannel(
            connection: connection, queue: queue, maxMessageLength: RemoteProtocol.maxClientMessageLength
        )
        pending.append(channel)
        channel.onClose = { [weak self, weak channel] error in
            guard let self, let channel else { return }
            if let error { self.log.info("Connection closed: \(error, privacy: .public)") }
            self.pending.removeAll { $0 === channel }
            if self.session?.channel === channel { self.endSession() }
        }
        channel.onControl = { [weak self, weak channel] data in
            guard let self, let channel,
                  case .hello(let version, let deviceName)? = try? JSONDecoder().decode(ClientMessage.self, from: data)
            else { channel?.close(); return }
            guard version == RemoteProtocol.version else {
                channel.send(HostMessage.issue(.versionMismatch))
                return
            }
            self.pending.removeAll { $0 === channel }
            self.startSession(channel, deviceName: String(deviceName.prefix(60)))
        }
        channel.start()
    }

    /// A new connection replaces the old one, so an iPhone that changed networks can return at once.
    private func startSession(_ channel: MessageChannel, deviceName: String) {
        // Without this, both devices would reconnect automatically and interrupt each other forever.
        session?.channel.send(HostMessage.issue(.replaced))
        endSession()
        let session = HostSession(channel: channel, deviceName: deviceName, queue: queue)
        self.session = session
        session.start()
        DispatchQueue.main.async { self.onDevice?(deviceName) }
    }

    private func endSession() {
        guard let session else { return }
        self.session = nil
        session.end()
        DispatchQueue.main.async { self.onDevice?(nil) }
    }

    private func dropConnections() {
        pending.forEach { $0.close() }
        pending = []
        endSession()
    }

    /// The iPhone pings every second, so silence means that it is gone.
    private func dropSilentConnections() {
        let limit = Date().addingTimeInterval(-10)
        for channel in pending where channel.lastReceived < limit { channel.close() }
        if let session, session.channel.lastReceived < limit { endSession() }
    }
}
