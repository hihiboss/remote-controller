import AVFAudio
import CoreMedia
import Foundation

/// Mac sound travels as AAC packets: 48 kHz stereo, 1024 frames each.
public enum AudioCodec {
    public static let framesPerPacket: AVAudioFrameCount = 1024
    public static let pcmFormat = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
    static let bitrate = 128_000

    static let aacFormat: AVAudioFormat = {
        var description = AudioStreamBasicDescription(
            mSampleRate: 48_000, mFormatID: kAudioFormatMPEG4AAC, mFormatFlags: 0, mBytesPerPacket: 0,
            mFramesPerPacket: framesPerPacket, mBytesPerFrame: 0, mChannelsPerFrame: 2, mBitsPerChannel: 0, mReserved: 0
        )
        return AVAudioFormat(streamDescription: &description)!
    }()
}

public final class AudioEncoder {
    private let converter: AVAudioConverter
    private var pending: [AVAudioPCMBuffer] = []
    private var pendingFrames: AVAudioFrameCount = 0

    public init?() {
        guard let converter = AVAudioConverter(from: AudioCodec.pcmFormat, to: AudioCodec.aacFormat) else { return nil }
        converter.bitRate = AudioCodec.bitrate
        self.converter = converter
    }

    /// Accepts any buffer length and returns the packets that are complete.
    public func encode(_ buffer: AVAudioPCMBuffer) -> [Data] {
        guard buffer.format == AudioCodec.pcmFormat, buffer.frameLength > 0 else { return [] }
        pending.append(buffer)
        pendingFrames += buffer.frameLength

        var packets: [Data] = []
        while pendingFrames >= AudioCodec.framesPerPacket, let input = takePacketInput() {
            let output = AVAudioCompressedBuffer(
                format: AudioCodec.aacFormat, packetCapacity: 1, maximumPacketSize: converter.maximumOutputPacketSize
            )
            var isConsumed = false
            converter.convert(to: output, error: nil) { _, status in
                status.pointee = isConsumed ? .noDataNow : .haveData
                defer { isConsumed = true }
                return isConsumed ? nil : input
            }
            // The first packets only fill the encoder's look-ahead.
            if output.byteLength > 0 { packets.append(Data(bytes: output.data, count: Int(output.byteLength))) }
        }
        return packets
    }

    private func takePacketInput() -> AVAudioPCMBuffer? {
        guard let packet = AVAudioPCMBuffer(pcmFormat: AudioCodec.pcmFormat, frameCapacity: AudioCodec.framesPerPacket)
        else { return nil }
        while packet.frameLength < AudioCodec.framesPerPacket, let source = pending.first {
            let count = min(source.frameLength, AudioCodec.framesPerPacket - packet.frameLength)
            packet.append(source, from: 0, count: count)
            pending.removeFirst()
            if count < source.frameLength,
               let rest = AVAudioPCMBuffer(pcmFormat: source.format, frameCapacity: source.frameLength - count) {
                rest.append(source, from: count, count: source.frameLength - count)
                pending.insert(rest, at: 0)
            }
        }
        pendingFrames -= packet.frameLength
        return packet
    }
}

public final class AudioDecoder {
    private let converter: AVAudioConverter

    public init?() {
        guard let converter = AVAudioConverter(from: AudioCodec.aacFormat, to: AudioCodec.pcmFormat) else { return nil }
        self.converter = converter
    }

    public func decode(_ packet: Data) -> AVAudioPCMBuffer? {
        guard !packet.isEmpty, packet.count <= 8192,
              let output = AVAudioPCMBuffer(pcmFormat: AudioCodec.pcmFormat, frameCapacity: AudioCodec.framesPerPacket)
        else { return nil }
        let input = AVAudioCompressedBuffer(
            format: AudioCodec.aacFormat, packetCapacity: 1, maximumPacketSize: packet.count
        )
        packet.withUnsafeBytes { input.data.copyMemory(from: $0.baseAddress!, byteCount: packet.count) }
        input.byteLength = UInt32(packet.count)
        input.packetCount = 1
        input.packetDescriptions?.pointee = AudioStreamPacketDescription(
            mStartOffset: 0, mVariableFramesInPacket: 0, mDataByteSize: UInt32(packet.count)
        )

        var isConsumed = false
        let status = converter.convert(to: output, error: nil) { _, status in
            status.pointee = isConsumed ? .noDataNow : .haveData
            defer { isConsumed = true }
            return isConsumed ? nil : input
        }
        return status == .error || output.frameLength == 0 ? nil : output
    }
}

extension AVAudioPCMBuffer {
    /// Copies captured sound out of a sample buffer. Returns `nil` for formats other than `AudioCodec.pcmFormat`.
    public convenience init?(_ sampleBuffer: CMSampleBuffer) {
        let frames = AVAudioFrameCount(sampleBuffer.numSamples)
        guard frames > 0, let description = sampleBuffer.formatDescription,
              AVAudioFormat(cmAudioFormatDescription: description) == AudioCodec.pcmFormat
        else { return nil }
        self.init(pcmFormat: AudioCodec.pcmFormat, frameCapacity: frames)
        frameLength = frames
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sampleBuffer, at: 0, frameCount: Int32(frames), into: mutableAudioBufferList
        ) == noErr else { return nil }
    }

    public var isSilent: Bool {
        guard let channels = floatChannelData else { return true }
        return (0..<Int(format.channelCount)).allSatisfy { channel in
            UnsafeBufferPointer(start: channels[channel], count: Int(frameLength)).allSatisfy { $0 == 0 }
        }
    }

    fileprivate func append(_ source: AVAudioPCMBuffer, from start: AVAudioFrameCount, count: AVAudioFrameCount) {
        guard let target = floatChannelData, let origin = source.floatChannelData else { return }
        for channel in 0..<Int(format.channelCount) {
            (target[channel] + Int(frameLength)).update(from: origin[channel] + Int(start), count: Int(count))
        }
        frameLength += count
    }
}
