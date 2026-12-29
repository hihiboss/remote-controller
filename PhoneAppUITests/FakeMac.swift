import AVFAudio
import CoreMedia
import CoreVideo
import Foundation
import Network
import RemoteKit

/// Stands in for the Mac app inside the test process and records what the iPhone app sends.
final class FakeMac: @unchecked Sendable {
    let key = SecureTransport.makeKey()
    /// Varies like a real network.
    var pongDelay = 0.005...0.06
    var initialPointer = CGPoint(x: 0.5, y: 0.5)

    private let queue = DispatchQueue(label: "fake-mac")
    private let listener: NWListener
    private let encoder: VideoEncoder
    private var channel: MessageChannel?
    private var received: [ClientMessage] = []
    private var hellos = 0
    private var tone: DispatchSourceTimer?

    init() throws {
        let parameters = SecureTransport.parameters(key: key)
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        encoder = try VideoEncoder(width: 1920, height: 1080, bitrate: 4_000_000)
        listener.newConnectionHandler = { [unowned self] in accept($0) }
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
        listener.start(queue: queue)
        guard ready.wait(timeout: .now() + 5) == .success else { throw CocoaError(.featureUnsupported) }
    }

    deinit {
        listener.cancel()
    }

    func link(key: Data? = nil) -> URL {
        PairingInfo(name: "Fake Mac", hosts: ["127.0.0.1"], port: listener.port!.rawValue, key: key ?? self.key).url
    }

    /// Everything received since the last call, without pings and receipts.
    func takeInput() -> [ClientMessage] {
        queue.sync {
            defer { received = [] }
            return received
        }
    }

    /// Waits for input that follows an animation, such as a closing menu.
    func nextInput() -> [ClientMessage] {
        let deadline = Date().addingTimeInterval(3)
        while queue.sync(execute: { received.isEmpty }), Date() < deadline { Thread.sleep(forTimeInterval: 0.05) }
        Thread.sleep(forTimeInterval: 0.4)
        return takeInput()
    }

    var connections: Int { queue.sync { hellos } }

    func sendClipboard(_ text: String) {
        queue.sync { channel?.send(HostMessage.clipboard(text)) }
    }

    func replaceWithOtherDevice() {
        queue.sync {
            channel?.send(HostMessage.issue(.replaced))
            channel?.close()
        }
    }

    func dropConnection() {
        queue.sync {
            tone?.cancel()
            channel?.close()
        }
    }

    private func accept(_ connection: NWConnection) {
        let channel = MessageChannel(
            connection: connection, queue: queue, maxMessageLength: RemoteProtocol.maxClientMessageLength
        )
        self.channel = channel
        channel.onControl = { [unowned self, unowned channel] data in
            guard let message = try? JSONDecoder().decode(ClientMessage.self, from: data) else { return }
            switch message {
            case .hello:
                hellos += 1
                channel.send(HostMessage.welcome(macName: "Fake Mac", hosts: ["127.0.0.1"]))
                channel.send(HostMessage.display(width: 1920, height: 1080))
                sendPicture(to: channel)
            case .ping:
                queue.asyncAfter(deadline: .now() + .random(in: pongDelay)) { [weak channel] in
                    channel?.send(HostMessage.pong)
                }
            case .frameReceived: break
            case .requestKeyframe: sendPicture(to: channel)
            case .copySelection:
                received.append(message)
                channel.send(HostMessage.clipboard("맥에서 복사한 글"))
            case .setAudio(let isOn):
                received.append(message)
                tone?.cancel()
                tone = isOn ? startTone(on: channel) : nil
            default: received.append(message)
            }
        }
        channel.start()
    }

    /// Very quiet 440 Hz tone in real time.
    private func startTone(on channel: MessageChannel) -> DispatchSourceTimer? {
        guard let encoder = AudioEncoder() else { return nil }
        var position = 0
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: 0.02)
        timer.setEventHandler { [weak channel] in
            let buffer = AVAudioPCMBuffer(pcmFormat: AudioCodec.pcmFormat, frameCapacity: 960)!
            buffer.frameLength = 960
            for index in 0..<960 {
                let value = Float(0.01 * sin(2 * Double.pi * 440 * Double(position + index) / 48_000))
                buffer.floatChannelData![0][index] = value
                buffer.floatChannelData![1][index] = value
            }
            position += 960
            for packet in encoder.encode(buffer) { channel?.send(audio: packet) }
        }
        timer.resume()
        return timer
    }

    private func sendPicture(to channel: MessageChannel) {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(
            nil, 1920, 1080, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer
        )
        guard let buffer else { return }
        CVPixelBufferLockBaseAddress(buffer, [])
        for plane in 0...1 {
            memset(
                CVPixelBufferGetBaseAddressOfPlane(buffer, plane)!, plane == 0 ? 110 : 150,
                CVPixelBufferGetBytesPerRowOfPlane(buffer, plane) * CVPixelBufferGetHeightOfPlane(buffer, plane)
            )
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        encoder.encode(buffer, at: CMClockGetTime(CMClockGetHostTimeClock()), forceKeyframe: true) { [initialPointer] output in
            guard let output else { return }
            channel.send(VideoFrame(
                id: 1, isKeyframe: true, pointer: initialPointer,
                parameterSets: output.parameterSets, data: output.data
            ))
        }
    }
}
