import CoreGraphics
import Foundation
import Testing
@testable import RemoteKit

@Suite struct PairingTests {
    let info = PairingInfo(
        name: "거실의 Mac mini & 친구", hosts: ["100.64.0.1", "Mac.local"], port: 47800, key: SecureTransport.makeKey()
    )

    @Test func linkRoundTrip() {
        #expect(PairingInfo(url: info.url) == info)
    }

    @Test(arguments: [
        "https://pair?name=a&host=b&port=1&key=c",
        "remotecontroller://pair?name=a&port=47800&key=AAAA",
        "remotecontroller://pair?name=a&host=b&port=47800&key=AAAA",
        "remotecontroller://pair?name=a&host=b&port=99999&key=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA",
    ])
    func rejectsInvalidLinks(_ link: String) {
        #expect(PairingInfo(url: URL(string: link)!) == nil)
    }

    @Test func limitsWhatAnotherDeviceSends() {
        #expect(PairingInfo.accepts(name: "Mac", hosts: Array(repeating: "a", count: 8)))
        #expect(!PairingInfo.accepts(name: "Mac", hosts: []))
        #expect(!PairingInfo.accepts(name: "Mac", hosts: Array(repeating: "a", count: 9)))
        #expect(!PairingInfo.accepts(name: "Mac", hosts: ["a", ""]))
        #expect(!PairingInfo.accepts(name: "Mac", hosts: [String(repeating: "a", count: 256)]))
        #expect(!PairingInfo.accepts(name: String(repeating: "a", count: 257), hosts: ["a"]))
    }
}

@Suite struct VideoFrameTests {
    let frame = VideoFrame(
        id: 70_000, isKeyframe: true, pointer: CGPoint(x: 0.25, y: 0.5),
        parameterSets: [Data([1, 2]), Data([3])], data: Data([9, 8, 7])
    )

    @Test func roundTrip() {
        #expect(VideoFrame(encoded: frame.encoded()) == frame)
    }

    @Test func rejectsTruncatedHeader() {
        let encoded = frame.encoded()
        for length in 0..<(encoded.count - frame.data.count) {
            #expect(VideoFrame(encoded: encoded.prefix(length)) == nil)
        }
    }
}

@Suite struct KeyMapTests {
    @Test func mapsLatinAndHangulToTheSameKey() {
        #expect(KeyMap.key(for: "c")?.code == 8)
        #expect(KeyMap.key(for: "ㅊ")?.code == 8)
        #expect(KeyMap.key(for: "ㅊ")?.shift == false)
    }

    @Test func reportsShift() {
        #expect(KeyMap.key(for: "A")! == (0, true))
        #expect(KeyMap.key(for: "?")! == (44, true))
        #expect(KeyMap.key(for: "ㄲ")! == (15, true))
    }

    @Test func ignoresCharactersWithoutAKey() {
        #expect(KeyMap.key(for: "한") == nil)
        #expect(KeyMap.key(for: "😀") == nil)
    }
}

@Suite struct FlowControllerTests {
    @Test func stopsWhenReceiptsStop() {
        var flow = FlowController()
        var sent: UInt32 = 0
        while flow.canSend, sent < 100 {
            sent += 1
            flow.didSend(id: sent, bytes: 1000, at: 0)
        }
        #expect(sent == 3)
        flow.didReceiveReceipt(id: 2, at: 0.01)
        #expect(flow.canSend)
    }

    @Test func allowsMoreFramesOnDistantConnections() {
        var flow = FlowController()
        flow.didSend(id: 1, bytes: 1000, at: 0)
        flow.didReceiveReceipt(id: 1, at: 0.1)
        #expect(flow.maxPending == 8)
    }

    @Test func lowersBitrateWhenDelayGrowsAndRecovers() {
        var flow = FlowController()
        var id: UInt32 = 0
        var now: TimeInterval = 1
        func run(_ flow: inout FlowController, delay: TimeInterval, seconds: TimeInterval) {
            let end = now + seconds
            while now < end {
                id += 1
                flow.didSend(id: id, bytes: flow.bitrate / 8 / 30, at: now)
                now += max(delay, 1.0 / 30)
                flow.didReceiveReceipt(id: id, at: now)
            }
        }
        run(&flow, delay: 0.034, seconds: 1)
        let start = flow.bitrate
        run(&flow, delay: 0.4, seconds: 4)
        let congested = flow.bitrate
        #expect(congested < start / 2)
        run(&flow, delay: 0.034, seconds: 10)
        #expect(flow.bitrate > congested)
    }

    @Test func idleScreenDoesNotRaiseBitrate() {
        var flow = FlowController()
        let start = flow.bitrate
        for step in 1...50 {
            flow.didSend(id: UInt32(step), bytes: 200, at: Double(step))
            flow.didReceiveReceipt(id: UInt32(step), at: Double(step) + 0.01)
        }
        #expect(flow.bitrate == start)
    }

    /// Recorded with a real iPhone on Wi-Fi: about 10 ms per frame, but often around 100 ms after a short pause.
    @Test func lateFramesAfterAPauseDoNotLowerBitrate() {
        var flow = FlowController()
        let start = flow.bitrate
        var link = SimulatedLink(capacity: 50_000_000, roundTrip: 0.009)
        for _ in 1...20 {
            link.stall(0.1)
            link.stream(&flow, seconds: 2, usage: 0.1)
            link.pause(1)
        }
        #expect(flow.bitrate >= start)
    }

    @Test func slowConnectionKeepsDelayShort() {
        var flow = FlowController()
        var link = SimulatedLink(capacity: 3_000_000, roundTrip: 0.05)
        link.stream(&flow, seconds: 10)
        let delays = link.stream(&flow, seconds: 50).sorted()
        #expect(delays[delays.count * 95 / 100] < 0.2)
        #expect((2_000_000...4_500_000).contains(flow.bitrate))
    }
}

/// Frames wait behind each other and need time to transmit.
private struct SimulatedLink {
    let capacity: Double
    let roundTrip: TimeInterval
    private var now: TimeInterval = 1
    private var freeAt: TimeInterval = 0
    private var id: UInt32 = 0
    private var receipts: [(id: UInt32, sentAt: TimeInterval, at: TimeInterval)] = []

    init(capacity: Double, roundTrip: TimeInterval) {
        self.capacity = capacity
        self.roundTrip = roundTrip
    }

    /// Sends a moving picture that needs `usage` of the bitrate. Returns the delay of every frame.
    @discardableResult
    mutating func stream(_ flow: inout FlowController, seconds: TimeInterval, usage: Double = 1) -> [TimeInterval] {
        var delays: [TimeInterval] = []
        let end = now + seconds
        while now < end {
            while let next = receipts.first, next.at <= now {
                receipts.removeFirst()
                flow.didReceiveReceipt(id: next.id, at: next.at)
                delays.append(next.at - next.sentAt)
            }
            if flow.canSend {
                id += 1
                let bytes = Int(Double(flow.bitrate) / 8 / 60 * usage)
                flow.didSend(id: id, bytes: bytes, at: now)
                freeAt = max(freeAt, now) + Double(bytes * 8) / capacity
                receipts.append((id, now, freeAt + roundTrip))
            }
            now += 1.0 / 60
        }
        return delays
    }

    mutating func stall(_ seconds: TimeInterval) { freeAt = now + seconds }
    mutating func pause(_ seconds: TimeInterval) { now += seconds }
}

@Suite struct ViewportTests {
    let portrait = CGRect(x: 0, y: 0, width: 390, height: 700)
    var viewport: Viewport {
        Viewport(contentSize: CGSize(width: 1920, height: 1080), fitArea: portrait, visibleArea: portrait)
    }

    @Test func fitsAndCentersAtZoomOne() {
        let frame = viewport.contentFrame
        #expect(abs(frame.width - 390) < 0.01)
        #expect(abs(frame.midY - 350) < 0.01)
    }

    @Test func pointerStaysPutWhileZooming() {
        var viewport = viewport
        let pointer = CGPoint(x: 0.5, y: 0.5)
        let before = viewport.position(of: pointer)
        viewport.setZoom(3, pointer: pointer)
        let after = viewport.position(of: pointer)
        #expect(abs(before.x - after.x) < 0.01 && abs(before.y - after.y) < 0.01)
    }

    @Test func neverShowsSpaceBeyondTheScreenEdge() {
        var viewport = viewport
        viewport.setZoom(5, pointer: CGPoint(x: 0.5, y: 0.5))
        for pointer in [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 1)] {
            viewport.follow(pointer: pointer)
            #expect(viewport.contentFrame.minX <= 0.01 && viewport.contentFrame.maxX >= 389.99)
            #expect(portrait.insetBy(dx: -0.01, dy: -0.01).contains(viewport.position(of: pointer)))
        }
    }

    @Test func pointerStaysAboveTheKeyboard() {
        var viewport = viewport
        viewport.setZoom(4, pointer: CGPoint(x: 0.5, y: 0.9))
        viewport.visibleArea = CGRect(x: 0, y: 0, width: 390, height: 300)
        viewport.follow(pointer: CGPoint(x: 0.5, y: 0.9))
        #expect(viewport.position(of: CGPoint(x: 0.5, y: 0.9)).y <= 300)
    }

    @Test func zoomIsLimited() {
        var viewport = viewport
        viewport.setZoom(0.2, pointer: .zero)
        #expect(viewport.zoom == 1)
        viewport.setZoom(100, pointer: .zero)
        #expect(viewport.zoom == Viewport.maxZoom)
    }

    @Test func contentUnderTheFingersStaysPutWhileZooming() {
        var viewport = viewport
        let fingers = CGPoint(x: 250, y: 330)
        let content = viewport.contentPoint(at: fingers)
        viewport.setZoom(4, anchor: fingers)
        let after = viewport.position(of: content)
        #expect(abs(after.x - fingers.x) < 0.01 && abs(after.y - fingers.y) < 0.01)
    }

    @Test func panStopsAtTheScreenEdge() {
        var viewport = viewport
        viewport.setZoom(4, anchor: CGPoint(x: 195, y: 350))
        viewport.pan(by: CGPoint(x: 10_000, y: 10_000))
        #expect(abs(viewport.contentFrame.minX) < 0.01 && abs(viewport.contentFrame.minY) < 0.01)
    }
}
