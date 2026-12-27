import Foundation

/// Decides when the next frame may be encoded and at what bitrate, using the iPhone's receipts.
///
/// Encoded frames depend on earlier ones, so they cannot be dropped once sent.
/// Limiting unacknowledged frames keeps delay low by skipping captures before encoding.
public struct FlowController {
    public static let bitrateRange = 1_500_000...20_000_000

    public private(set) var bitrate = 8_000_000

    private struct Pending {
        let id: UInt32
        let sentAt: TimeInterval
        let bytes: Int
    }

    private struct Window {
        let start: TimeInterval
        /// Of the frames sent in this window. Interference delays some frames.
        /// Only a connection that is too slow for the bitrate delays all of them.
        var shortestDelay = TimeInterval.infinity
        var bytes = 0
    }

    private var pending: [Pending] = []
    /// Delay of a frame that does not wait behind others.
    private var baseDelay: TimeInterval?
    private var window: Window?
    private var lastReceipt: TimeInterval = 0

    public init() {}

    public var canSend: Bool { pending.count < maxPending }

    /// Enough frames to fill the round trip at 60 fps, plus two for jitter.
    var maxPending: Int {
        min(max(Int(((baseDelay ?? 0) * 60).rounded(.up)) + 2, 3), 14)
    }

    public mutating func didSend(id: UInt32, bytes: Int, at now: TimeInterval) {
        // After a pause the next frames often arrive late, probably because the iPhone's radio was asleep.
        // Measuring starts over with the first receipt after the pause.
        if pending.isEmpty, now - lastReceipt > 0.2 { window = nil }
        pending.append(Pending(id: id, sentAt: now, bytes: bytes))
    }

    public mutating func didReceiveReceipt(id: UInt32, at now: TimeInterval) {
        guard let index = pending.firstIndex(where: { $0.id == id }) else { return }
        let sentAt = pending[index].sentAt
        let bytes = pending[...index].reduce(0) { $0 + $1.bytes }
        pending.removeSubrange(...index)
        lastReceipt = now

        let delay = now - sentAt
        let base = min(delay, baseDelay ?? delay)
        baseDelay = base

        guard var window else {
            self.window = Window(start: now)
            return
        }
        window.bytes += bytes
        if sentAt >= window.start { window.shortestDelay = min(window.shortestDelay, delay) }
        self.window = window

        let elapsed = now - window.start
        guard elapsed >= 0.5, window.shortestDelay.isFinite else { return }
        self.window = Window(start: now)

        // With more data than the connection can carry, the pending frames alone take longer than this.
        let limit = base + 0.03
        if window.shortestDelay > limit {
            setBitrate(Double(bitrate) * min(max(limit / window.shortestDelay, 0.5), 0.85))
            // If lowering does not help, the route itself became slower. Accept that step by step.
            baseDelay = base + (window.shortestDelay - base) * 0.2
        } else if Double(window.bytes * 8) / elapsed > Double(bitrate) * 0.5 {
            // Raise only when the current bitrate is really used. An idle screen proves nothing.
            setBitrate(Double(bitrate) * 1.1)
        }
    }

    private mutating func setBitrate(_ value: Double) {
        bitrate = min(max(Int(value), Self.bitrateRange.lowerBound), Self.bitrateRange.upperBound)
    }
}
