import AVFAudio
import Foundation
import Testing
@testable import RemoteKit

@Suite struct AudioCodecTests {
    /// Encodes a tone in buffers of different sizes and checks what comes out.
    @Test(arguments: [960, 1024, 480]) func toneSurvivesTheRoundTrip(bufferLength: Int) throws {
        let encoder = try #require(AudioEncoder())
        let decoder = try #require(AudioDecoder())
        var decoded: [Float] = []
        var bytes = 0
        var position = 0
        while position < 48_000 {
            let buffer = tone(from: position, count: bufferLength)
            position += bufferLength
            for packet in encoder.encode(buffer) {
                bytes += packet.count
                guard let output = decoder.decode(packet) else { continue }
                decoded += UnsafeBufferPointer(start: output.floatChannelData![0], count: Int(output.frameLength))
            }
        }

        #expect(decoded.count > 44_000)
        #expect(bytes * 8 < 200_000)
        let steady = decoded[10_000..<40_000]
        let loudness = (steady.reduce(0) { $0 + $1 * $1 } / Float(steady.count)).squareRoot()
        #expect(abs(loudness - 0.5 / Float(2).squareRoot()) < 0.02)
        let crossings = zip(steady, steady.dropFirst()).filter { $0 < 0 && $1 >= 0 }.count
        #expect(abs(Double(crossings) - 440.0 * 30_000 / 48_000) <= 1)
    }

    @Test func damagedPacketsDoNotCrash() throws {
        let decoder = try #require(AudioDecoder())
        _ = decoder.decode(Data((0..<300).map { UInt8(truncatingIfNeeded: $0 &* 37) }))
        #expect(decoder.decode(Data()) == nil)
        #expect(decoder.decode(Data(count: 100_000)) == nil)
    }

    @Test func detectsSilence() {
        let silent = AVAudioPCMBuffer(pcmFormat: AudioCodec.pcmFormat, frameCapacity: 100)!
        silent.frameLength = 100
        #expect(silent.isSilent)
        #expect(!tone(from: 0, count: 100).isSilent)
    }

    private func tone(from start: Int, count: Int) -> AVAudioPCMBuffer {
        let buffer = AVAudioPCMBuffer(pcmFormat: AudioCodec.pcmFormat, frameCapacity: AVAudioFrameCount(count))!
        buffer.frameLength = AVAudioFrameCount(count)
        for index in 0..<count {
            let value = Float(0.5 * sin(2 * Double.pi * 440 * Double(start + index) / 48_000))
            buffer.floatChannelData![0][index] = value
            buffer.floatChannelData![1][index] = value
        }
        return buffer
    }
}
