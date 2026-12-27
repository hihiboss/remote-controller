import CoreMedia
import Foundation
import VideoToolbox

/// Hardware HEVC encoder tuned for screen sharing: no frame reordering, keyframes only on request.
public final class VideoEncoder: @unchecked Sendable {
    public struct Output: Sendable {
        public let isKeyframe: Bool
        public let parameterSets: [Data]
        public let data: Data
    }

    public struct EncoderError: Error {
        public let status: OSStatus
    }

    private let session: VTCompressionSession

    public init(width: Int, height: Int, bitrate: Int) throws {
        var created: VTCompressionSession?
        let status = VTCompressionSessionCreate(
            allocator: nil, width: Int32(width), height: Int32(height),
            codecType: kCMVideoCodecType_HEVC, encoderSpecification: nil,
            imageBufferAttributes: nil, compressedDataAllocator: nil,
            outputCallback: nil, refcon: nil, compressionSessionOut: &created
        )
        guard status == noErr, let created else { throw EncoderError(status: status) }
        session = created

        set(kVTCompressionPropertyKey_RealTime, true)
        set(kVTCompressionPropertyKey_AllowFrameReordering, false)
        set(kVTCompressionPropertyKey_ProfileLevel, kVTProfileLevel_HEVC_Main_AutoLevel)
        set(kVTCompressionPropertyKey_ExpectedFrameRate, 60)
        set(kVTCompressionPropertyKey_MaxKeyFrameInterval, Int32.max)
        set(kVTCompressionPropertyKey_ColorPrimaries, kCMFormatDescriptionColorPrimaries_ITU_R_709_2)
        set(kVTCompressionPropertyKey_TransferFunction, kCMFormatDescriptionTransferFunction_ITU_R_709_2)
        set(kVTCompressionPropertyKey_YCbCrMatrix, kCMFormatDescriptionYCbCrMatrix_ITU_R_709_2)
        setBitrate(bitrate)
        VTCompressionSessionPrepareToEncodeFrames(session)
    }

    deinit {
        VTCompressionSessionInvalidate(session)
    }

    public func setBitrate(_ bitrate: Int) {
        set(kVTCompressionPropertyKey_AverageBitRate, bitrate)
    }

    /// `completion` runs on a VideoToolbox thread. It receives `nil` when the frame was not encoded.
    public func encode(
        _ pixelBuffer: CVPixelBuffer, at time: CMTime, forceKeyframe: Bool,
        completion: @escaping @Sendable (Output?) -> Void
    ) {
        let properties = forceKeyframe ? [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary : nil
        let status = VTCompressionSessionEncodeFrame(
            session, imageBuffer: pixelBuffer, presentationTimeStamp: time, duration: .invalid,
            frameProperties: properties, infoFlagsOut: nil
        ) { status, _, sampleBuffer in
            guard status == noErr, let sampleBuffer else { return completion(nil) }
            completion(Self.output(from: sampleBuffer))
        }
        if status != noErr { completion(nil) }
    }

    private func set(_ key: CFString, _ value: Any) {
        VTSessionSetProperty(session, key: key, value: value as CFTypeRef)
    }

    private static func output(from sampleBuffer: CMSampleBuffer) -> Output? {
        guard let block = sampleBuffer.dataBuffer, let data = try? block.dataBytes() else { return nil }
        let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
            as? [[CFString: Any]]
        let isKeyframe = !(attachments?.first?[kCMSampleAttachmentKey_NotSync] as? Bool ?? false)

        var sets: [Data] = []
        if isKeyframe, let format = sampleBuffer.formatDescription {
            var count = 0
            CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(
                format, parameterSetIndex: 0, parameterSetPointerOut: nil, parameterSetSizeOut: nil,
                parameterSetCountOut: &count, nalUnitHeaderLengthOut: nil
            )
            for index in 0..<count {
                var pointer: UnsafePointer<UInt8>?
                var size = 0
                CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(
                    format, parameterSetIndex: index, parameterSetPointerOut: &pointer, parameterSetSizeOut: &size,
                    parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil
                )
                if let pointer { sets.append(Data(bytes: pointer, count: size)) }
            }
        }
        return Output(isKeyframe: isKeyframe, parameterSets: sets, data: data)
    }
}

/// Turns received frames into sample buffers that a display layer decodes and shows at once.
public struct VideoSampleBuilder {
    private var format: CMVideoFormatDescription?

    public init() {}

    /// Returns `nil` until the first keyframe arrives.
    public mutating func sampleBuffer(for frame: VideoFrame) -> CMSampleBuffer? {
        if !frame.parameterSets.isEmpty {
            format = Self.makeFormat(frame.parameterSets)
        }
        guard let format, !frame.data.isEmpty,
              let block = Self.makeBlock(frame.data),
              let sample = try? CMSampleBuffer(
                  dataBuffer: block, formatDescription: format, numSamples: 1,
                  sampleTimings: [CMSampleTimingInfo(
                      duration: .invalid, presentationTimeStamp: .zero, decodeTimeStamp: .invalid
                  )],
                  sampleSizes: [frame.data.count]
              )
        else { return nil }

        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true)
            as? [NSMutableDictionary] {
            attachments.first?[kCMSampleAttachmentKey_DisplayImmediately] = true
            attachments.first?[kCMSampleAttachmentKey_NotSync] = !frame.isKeyframe
        }
        return sample
    }

    private static func makeFormat(_ sets: [Data]) -> CMVideoFormatDescription? {
        // HEVC needs at least a video, a sequence and a picture parameter set.
        guard sets.count >= 3, sets.allSatisfy({ !$0.isEmpty }) else { return nil }
        let buffers = sets.map { [UInt8]($0) }
        return withPointers(to: buffers) { pointers in
            var format: CMVideoFormatDescription?
            CMVideoFormatDescriptionCreateFromHEVCParameterSets(
                allocator: nil, parameterSetCount: pointers.count, parameterSetPointers: pointers,
                parameterSetSizes: buffers.map(\.count), nalUnitHeaderLength: 4, extensions: nil,
                formatDescriptionOut: &format
            )
            return format
        }
    }

    private static func withPointers<Result>(
        to buffers: [[UInt8]], _ collected: [UnsafePointer<UInt8>] = [],
        _ body: ([UnsafePointer<UInt8>]) -> Result
    ) -> Result {
        guard let first = buffers.first else { return body(collected) }
        return first.withUnsafeBufferPointer { buffer in
            withPointers(to: Array(buffers.dropFirst()), collected + [buffer.baseAddress!], body)
        }
    }

    private static func makeBlock(_ data: Data) -> CMBlockBuffer? {
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(
            allocator: nil, memoryBlock: nil, blockLength: data.count, blockAllocator: nil,
            customBlockSource: nil, offsetToData: 0, dataLength: data.count, flags: 0, blockBufferOut: &block
        ) == noErr, let block else { return nil }
        let status = data.withUnsafeBytes {
            CMBlockBufferReplaceDataBytes(
                with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: data.count
            )
        }
        return status == noErr ? block : nil
    }
}
