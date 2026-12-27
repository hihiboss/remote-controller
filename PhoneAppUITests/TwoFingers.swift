import XCTest

/// Two-finger gestures with the fingers side by side.
/// The public XCTest API can only place them at opposite ends of an element, so this uses its private event API.
enum TwoFingers {
    static func tap(at point: CGPoint) throws {
        try perform(at: point, movingBy: .zero, duration: 0.05)
    }

    /// Takes one second. XCTest merges faster movements into a single step without any velocity.
    static func drag(from point: CGPoint, by distance: CGVector) throws {
        try perform(at: point, movingBy: distance, duration: 1)
    }

    private static func perform(at point: CGPoint, movingBy distance: CGVector, duration: Double) throws {
        let record = try allocate("XCSynthesizedEventRecord")
        typealias InitRecord = @convention(c) (NSObject, Selector, NSString, Int) -> NSObject
        let initRecord = NSSelectorFromString("initWithName:interfaceOrientation:")
        let event = unsafeBitCast(record.method(for: initRecord), to: InitRecord.self)(
            record, initRecord, "two fingers", 1
        )

        for offset in [-30.0, 30.0] {
            let path = try allocate("XCPointerEventPath")
            typealias InitPath = @convention(c) (NSObject, Selector, CGPoint, Double) -> NSObject
            let initPath = NSSelectorFromString("initForTouchAtPoint:offset:")
            let start = CGPoint(x: point.x + offset, y: point.y)
            let finger = unsafeBitCast(path.method(for: initPath), to: InitPath.self)(path, initPath, start, 0)

            typealias Move = @convention(c) (NSObject, Selector, CGPoint, Double) -> Void
            let move = NSSelectorFromString("moveToPoint:atOffset:")
            if distance != .zero {
                for step in 1...20 {
                    let part = Double(step) / 20
                    let target = CGPoint(x: start.x + distance.dx * part, y: start.y + distance.dy * part)
                    unsafeBitCast(finger.method(for: move), to: Move.self)(finger, move, target, duration * part)
                }
            }
            typealias Lift = @convention(c) (NSObject, Selector, Double) -> Void
            let lift = NSSelectorFromString("liftUpAtOffset:")
            unsafeBitCast(finger.method(for: lift), to: Lift.self)(finger, lift, duration)
            event.perform(NSSelectorFromString("addPointerEventPath:"), with: finger)
        }

        typealias Synthesize = @convention(c) (NSObject, Selector, UnsafeMutablePointer<NSError?>?) -> Bool
        let synthesize = NSSelectorFromString("synthesizeWithError:")
        let succeeded = unsafeBitCast(event.method(for: synthesize), to: Synthesize.self)(event, synthesize, nil)
        XCTAssertTrue(succeeded)
    }

    private static func allocate(_ name: String) throws -> NSObject {
        let type = try XCTUnwrap(NSClassFromString(name) as? NSObject.Type, "\(name) is not available")
        return try XCTUnwrap(type.perform(NSSelectorFromString("alloc"))?.takeUnretainedValue() as? NSObject)
    }
}
