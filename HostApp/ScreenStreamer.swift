import AVFAudio
import CoreGraphics
import CoreMedia
import RemoteKit
import ScreenCaptureKit

/// Captures the main display. Callbacks run on `queue`.
final class ScreenStreamer: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    struct NoDisplay: Error {}

    var onFrame: ((CVPixelBuffer) -> Void)?
    var onAudio: ((AVAudioPCMBuffer) -> Void)?
    var onStop: (() -> Void)?

    private static let maxDimension = 2560.0
    private let queue: DispatchQueue
    private var stream: SCStream?

    init(queue: DispatchQueue) {
        self.queue = queue
    }

    /// Returns the bounds of the captured display in global coordinates.
    func start(capturesAudio: Bool) async throws -> CGRect {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        let mainID = CGMainDisplayID()
        guard let display = content.displays.first(where: { $0.displayID == mainID }) ?? content.displays.first
        else { throw NoDisplay() }

        let mode = CGDisplayCopyDisplayMode(display.displayID)
        let pixels = CGSize(width: mode?.pixelWidth ?? display.width, height: mode?.pixelHeight ?? display.height)
        let scale = min(1, Self.maxDimension / max(pixels.width, pixels.height))

        let configuration = SCStreamConfiguration()
        // HEVC with 4:2:0 color needs even dimensions.
        configuration.width = Int(pixels.width * scale) & ~1
        configuration.height = Int(pixels.height * scale) & ~1
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        configuration.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        configuration.colorSpaceName = CGColorSpace.itur_709
        configuration.colorMatrix = CGDisplayStream.yCbCrMatrix_ITU_R_709_2
        configuration.queueDepth = 5
        configuration.showsCursor = true
        configuration.capturesAudio = capturesAudio
        configuration.sampleRate = Int(AudioCodec.pcmFormat.sampleRate)
        configuration.channelCount = Int(AudioCodec.pcmFormat.channelCount)

        let filter = SCContentFilter(display: display, excludingWindows: [])
        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        if capturesAudio { try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue) }
        try await stream.startCapture()
        self.stream = stream
        return CGDisplayBounds(display.displayID)
    }

    func stop() {
        onFrame = nil
        onAudio = nil
        onStop = nil
        stream?.stopCapture { _ in }
        stream = nil
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        if type == .audio {
            if let buffer = AVAudioPCMBuffer(sampleBuffer) { onAudio?(buffer) }
            return
        }
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
              attachments.first?[.status] as? Int == SCFrameStatus.complete.rawValue,
              let image = sampleBuffer.imageBuffer
        else { return }
        onFrame?(image)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        queue.async { self.onStop?() }
    }
}
