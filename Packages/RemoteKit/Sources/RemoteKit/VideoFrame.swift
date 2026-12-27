import CoreGraphics
import Foundation

/// One encoded HEVC frame plus the pointer position at the time it was captured.
public struct VideoFrame: Equatable, Sendable {
    public var id: UInt32
    public var isKeyframe: Bool
    /// Pointer position in the display, from (0, 0) at the top left to (1, 1).
    public var pointer: CGPoint
    /// VPS, SPS and PPS. Present on keyframes only.
    public var parameterSets: [Data]
    /// Length-prefixed NAL units.
    public var data: Data

    public init(id: UInt32, isKeyframe: Bool, pointer: CGPoint, parameterSets: [Data], data: Data) {
        self.id = id
        self.isKeyframe = isKeyframe
        self.pointer = pointer
        self.parameterSets = parameterSets
        self.data = data
    }

    public func encoded() -> Data {
        var out = Data(capacity: data.count + 256)
        out.append(bigEndian: id)
        out.append(isKeyframe ? 1 : 0)
        out.append(bigEndian: Float(pointer.x).bitPattern)
        out.append(bigEndian: Float(pointer.y).bitPattern)
        out.append(UInt8(parameterSets.count))
        for set in parameterSets {
            out.append(bigEndian: UInt32(set.count))
            out.append(set)
        }
        out.append(data)
        return out
    }

    public init?(encoded: Data) {
        var reader = ByteReader(encoded)
        guard let id = reader.uint32(),
              let flags = reader.bytes(1)?.first,
              let x = reader.uint32(),
              let y = reader.uint32(),
              let setCount = reader.bytes(1)?.first
        else { return nil }

        var sets: [Data] = []
        for _ in 0..<setCount {
            guard let length = reader.uint32(), let set = reader.bytes(Int(length)) else { return nil }
            sets.append(set)
        }

        self.init(
            id: id,
            isKeyframe: flags & 1 == 1,
            pointer: CGPoint(x: Double(Float(bitPattern: x)), y: Double(Float(bitPattern: y))),
            parameterSets: sets,
            data: reader.remaining()
        )
    }
}

extension Data {
    mutating func append(bigEndian value: UInt32) {
        Swift.withUnsafeBytes(of: value.bigEndian) { append(contentsOf: $0) }
    }
}

struct ByteReader {
    private let data: Data
    private var offset: Data.Index

    init(_ data: Data) {
        self.data = data
        offset = data.startIndex
    }

    mutating func bytes(_ count: Int) -> Data? {
        guard count >= 0, data.endIndex - offset >= count else { return nil }
        defer { offset += count }
        return Data(data[offset..<offset + count])
    }

    mutating func uint32() -> UInt32? {
        bytes(4)?.reduce(0) { $0 << 8 | UInt32($1) }
    }

    mutating func remaining() -> Data {
        defer { offset = data.endIndex }
        return Data(data[offset...])
    }
}
