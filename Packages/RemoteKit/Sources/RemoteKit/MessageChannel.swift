import Foundation
import Network

/// Splits an `NWConnection` byte stream into messages: 1 byte kind, 4 bytes length, payload.
/// Every callback runs on `queue`, and every method must be called on it.
public final class MessageChannel: @unchecked Sendable {
    private enum Kind: UInt8 {
        case control = 0
        case video = 1
        case audio = 2
    }

    public var onReady: (() -> Void)?
    public var onControl: ((Data) -> Void)?
    public var onVideo: ((VideoFrame) -> Void)?
    public var onAudio: ((Data) -> Void)?
    /// Called once. The error is `nil` when the other side closed normally.
    public var onClose: ((NWError?) -> Void)?

    public private(set) var lastReceived = Date()
    public let connection: NWConnection

    /// Far more than a working connection has in flight. The other side has stopped reading.
    private static let maxUnsentBytes = 64 * 1024 * 1024
    private let queue: DispatchQueue
    private let maxMessageLength: Int
    private var isClosed = false
    private var unsentBytes = 0

    public init(connection: NWConnection, queue: DispatchQueue, maxMessageLength: Int) {
        self.connection = connection
        self.queue = queue
        self.maxMessageLength = maxMessageLength
    }

    public func start() {
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.lastReceived = Date()
                self.onReady?()
                self.receiveHeader()
            case .waiting(let error), .failed(let error):
                self.close(error)
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    public func send<Message: Encodable>(_ message: Message) {
        guard let payload = try? JSONEncoder().encode(message) else { return }
        send(.control, payload)
    }

    public func send(_ frame: VideoFrame) {
        send(.video, frame.encoded())
    }

    public func send(audio packet: Data) {
        send(.audio, packet)
    }

    /// Everything sent so far still arrives. Cancelling right away would discard it.
    public func close() {
        guard !isClosed, connection.state == .ready else { return close(nil) }
        connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .idempotent)
        // The other side normally closes as well. If it has disappeared, this ends the connection.
        queue.asyncAfter(deadline: .now() + 1) { [connection] in connection.cancel() }
        finish(nil)
    }

    private func close(_ error: NWError?) {
        guard !isClosed else { return }
        connection.cancel()
        finish(error)
    }

    private func finish(_ error: NWError?) {
        isClosed = true
        connection.stateUpdateHandler = nil
        let handler = onClose
        onReady = nil
        onControl = nil
        onVideo = nil
        onAudio = nil
        onClose = nil
        handler?(error)
    }

    private func send(_ kind: Kind, _ payload: Data) {
        guard !isClosed else { return }
        var packet = Data(capacity: payload.count + 5)
        packet.append(kind.rawValue)
        packet.append(bigEndian: UInt32(payload.count))
        packet.append(payload)
        let size = packet.count
        guard unsentBytes + size <= Self.maxUnsentBytes else { return close(nil) }
        unsentBytes += size
        connection.send(content: packet, completion: .contentProcessed { [weak self] error in
            self?.unsentBytes -= size
            if let error { self?.close(error) }
        })
    }

    private func receiveHeader() {
        receive(5) { [weak self] header in
            guard let self else { return }
            var reader = ByteReader(header)
            guard let kind = reader.bytes(1)?.first.flatMap(Kind.init(rawValue:)),
                  let length = reader.uint32().map(Int.init),
                  length > 0, length <= self.maxMessageLength
            else { return self.close(nil) }

            self.receive(length) { [weak self] payload in
                guard let self else { return }
                self.lastReceived = Date()
                switch kind {
                case .control:
                    self.onControl?(payload)
                case .video:
                    guard let frame = VideoFrame(encoded: payload) else { return self.close(nil) }
                    self.onVideo?(frame)
                case .audio:
                    self.onAudio?(payload)
                }
                self.receiveHeader()
            }
        }
    }

    private func receive(_ count: Int, _ completion: @escaping (Data) -> Void) {
        guard !isClosed else { return }
        connection.receive(minimumIncompleteLength: count, maximumLength: count) { [weak self] data, _, _, error in
            guard let self, !self.isClosed else { return }
            guard let data, data.count == count else { return self.close(error) }
            completion(data)
        }
    }
}
