import CoreMedia
import CoreVideo
import Foundation
import Network
import Testing
import VideoToolbox
@testable import RemoteKit

/// Real TLS connections over the loopback interface.
@Suite(.serialized) struct ChannelTests {
    enum Outcome: Equatable {
        case received(ClientMessage, VideoFrame)
        case refused
        case timedOut
    }

    @Test func sameKeyConnects() async throws {
        let key = SecureTransport.makeKey()
        let frame = VideoFrame(
            id: 1, isKeyframe: true, pointer: CGPoint(x: 0.5, y: 0.5),
            parameterSets: [Data([1])], data: Data(repeating: 7, count: 3_000_000)
        )
        let message = ClientMessage.text("안녕하세요 😀")
        let outcome = try await exchange(hostKey: key, clientKey: key, message: message, frame: frame)
        #expect(outcome == .received(message, frame))
    }

    @Test func differentKeyIsRefused() async throws {
        let key = SecureTransport.makeKey()
        var wrong = key
        wrong[0] ^= 1
        let frame = VideoFrame(id: 1, isKeyframe: true, pointer: .zero, parameterSets: [], data: Data([1]))
        let outcome = try await exchange(hostKey: key, clientKey: wrong, message: .ping, frame: frame)
        #expect(outcome == .refused)
    }

    @Test func messagesSentRightBeforeClosingArrive() async throws {
        let key = SecureTransport.makeKey()
        let frame = VideoFrame(
            id: 1, isKeyframe: true, pointer: .zero, parameterSets: [], data: Data(repeating: 7, count: 300_000)
        )
        for _ in 1...10 {
            let outcome = try await exchange(
                hostKey: key, clientKey: key, message: .ping, frame: frame, clientClosesAfterSending: true
            )
            #expect(outcome == .received(.ping, frame))
        }
    }

    @Test func closesWhenTheOtherSideStopsReading() async throws {
        let key = SecureTransport.makeKey()
        let frame = VideoFrame(id: 1, isKeyframe: true, pointer: .zero, parameterSets: [], data: Data([1]))
        let exchange = try Exchange(hostKey: key, clientKey: key, message: .ping, frame: frame)
        exchange.floodsSilentHost = true
        #expect(await withCheckedContinuation { exchange.run($0) } == .refused)
    }

    private func exchange(
        hostKey: Data, clientKey: Data, message: ClientMessage, frame: VideoFrame,
        clientClosesAfterSending: Bool = false
    ) async throws -> Outcome {
        let exchange = try Exchange(hostKey: hostKey, clientKey: clientKey, message: message, frame: frame)
        exchange.clientClosesAfterSending = clientClosesAfterSending
        return await withCheckedContinuation { exchange.run($0) }
    }

    /// All state is confined to `queue`.
    private final class Exchange: @unchecked Sendable {
        var clientClosesAfterSending = false
        var floodsSilentHost = false
        private let queue = DispatchQueue(label: "test")
        private let listener: NWListener
        private let clientKey: Data
        private let message: ClientMessage
        private let frame: VideoFrame
        private var channels: [MessageChannel] = []
        private var receivedMessage: ClientMessage?
        private var receivedFrame: VideoFrame?
        private var continuation: CheckedContinuation<Outcome, Never>?
        private var silentConnection: NWConnection?

        init(hostKey: Data, clientKey: Data, message: ClientMessage, frame: VideoFrame) throws {
            let parameters = SecureTransport.parameters(key: hostKey)
            parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
            listener = try NWListener(using: parameters)
            self.clientKey = clientKey
            self.message = message
            self.frame = frame
        }

        func run(_ continuation: CheckedContinuation<Outcome, Never>) {
            queue.async {
                self.continuation = continuation
                self.listener.newConnectionHandler = { self.accept($0) }
                self.listener.stateUpdateHandler = { state in
                    if case .ready = state, let port = self.listener.port { self.connect(to: port) }
                }
                self.listener.start(queue: self.queue)
                self.queue.asyncAfter(deadline: .now() + 10) { self.finish(.timedOut) }
            }
        }

        private func accept(_ connection: NWConnection) {
            if floodsSilentHost {
                silentConnection = connection
                return connection.start(queue: queue)
            }
            let host = MessageChannel(
                connection: connection, queue: queue, maxMessageLength: RemoteProtocol.maxClientMessageLength
            )
            channels.append(host)
            host.onReady = { [unowned host] in host.send(self.frame) }
            host.onControl = {
                self.receivedMessage = try? JSONDecoder().decode(ClientMessage.self, from: $0)
                self.finishIfComplete()
            }
            host.start()
        }

        private func connect(to port: NWEndpoint.Port) {
            let client = MessageChannel(
                connection: NWConnection(
                    host: "127.0.0.1", port: port, using: SecureTransport.parameters(key: clientKey)
                ),
                queue: queue, maxMessageLength: RemoteProtocol.maxHostMessageLength
            )
            channels.append(client)
            client.onReady = { [unowned client] in
                if self.floodsSilentHost { for _ in 1...80 { client.send(audio: Data(count: 1_000_000)) } }
                if !self.clientClosesAfterSending { client.send(self.message) }
            }
            client.onVideo = {
                self.receivedFrame = $0
                if self.clientClosesAfterSending {
                    client.onClose = nil
                    client.send(self.message)
                    client.close()
                }
                self.finishIfComplete()
            }
            client.onClose = { _ in self.finish(.refused) }
            client.start()
        }

        private func finishIfComplete() {
            if let receivedMessage, let receivedFrame { finish(.received(receivedMessage, receivedFrame)) }
        }

        private func finish(_ outcome: Outcome) {
            guard let continuation else { return }
            self.continuation = nil
            channels.forEach { $0.close() }
            silentConnection?.cancel()
            listener.cancel()
            continuation.resume(returning: outcome)
        }
    }
}

@Suite struct VideoCodecTests {
    /// Encodes gray frames, sends them through the wire format, decodes them and compares brightness.
    @Test func encodedFramesDecodeToTheSamePicture() async throws {
        let encoder = try VideoEncoder(width: 1280, height: 720, bitrate: 4_000_000)
        var builder = VideoSampleBuilder()
        var decoder: VTDecompressionSession?

        for (index, level) in [UInt8(60), 120, 180].enumerated() {
            let source = makeFrame(width: 1280, height: 720, luma: level)
            let time = CMTime(value: CMTimeValue(index), timescale: 60)
            let encoded: VideoEncoder.Output? = await withCheckedContinuation { continuation in
                encoder.encode(source, at: time, forceKeyframe: index == 0) { continuation.resume(returning: $0) }
            }
            let output = try #require(encoded)
            #expect(output.isKeyframe == (index == 0))
            #expect(output.parameterSets.isEmpty == (index != 0))

            let sent = VideoFrame(
                id: UInt32(index), isKeyframe: output.isKeyframe, pointer: .zero,
                parameterSets: output.parameterSets, data: output.data
            )
            let received = try #require(VideoFrame(encoded: sent.encoded()))
            let built = builder.sampleBuffer(for: received)
            let sample = try #require(built)

            if decoder == nil {
                VTDecompressionSessionCreate(
                    allocator: nil, formatDescription: sample.formatDescription!, decoderSpecification: nil,
                    imageBufferAttributes: nil, outputCallback: nil, decompressionSessionOut: &decoder
                )
            }
            let session = try #require(decoder)
            let decoded: UInt8 = await withCheckedContinuation { continuation in
                VTDecompressionSessionDecodeFrame(session, sampleBuffer: sample, flags: [], infoFlagsOut: nil) {
                    _, _, image, _, _ in
                    continuation.resume(returning: image.map(centerLuma) ?? 0)
                }
            }
            #expect(abs(Int(decoded) - Int(level)) <= 4)
        }
    }

    @Test func framesBeforeTheFirstKeyframeAreIgnored() {
        var builder = VideoSampleBuilder()
        let frame = VideoFrame(id: 1, isKeyframe: false, pointer: .zero, parameterSets: [], data: Data([1]))
        let sample = builder.sampleBuffer(for: frame)
        #expect(sample == nil)
    }
}

private func makeFrame(width: Int, height: Int, luma: UInt8) -> CVPixelBuffer {
    var buffer: CVPixelBuffer?
    CVPixelBufferCreate(
        nil, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
        [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer
    )
    let frame = buffer!
    CVPixelBufferLockBaseAddress(frame, [])
    for (plane, value) in [(0, luma), (1, 128)] {
        memset(
            CVPixelBufferGetBaseAddressOfPlane(frame, plane)!, Int32(value),
            CVPixelBufferGetBytesPerRowOfPlane(frame, plane) * CVPixelBufferGetHeightOfPlane(frame, plane)
        )
    }
    CVPixelBufferUnlockBaseAddress(frame, [])
    return frame
}

private func centerLuma(_ frame: CVPixelBuffer) -> UInt8 {
    CVPixelBufferLockBaseAddress(frame, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(frame, .readOnly) }
    let row = CVPixelBufferGetBytesPerRowOfPlane(frame, 0)
    let base = CVPixelBufferGetBaseAddressOfPlane(frame, 0)!.assumingMemoryBound(to: UInt8.self)
    return base[row * (CVPixelBufferGetHeight(frame) / 2) + CVPixelBufferGetWidth(frame) / 2]
}
