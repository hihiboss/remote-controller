import AppKit
import RemoteKit
import XCTest

/// Checks the macOS events made from iPhone input. The events are captured and never reach the system.
final class InputInjectorTests: XCTestCase {
    private var events: [CGEvent] = []
    private lazy var injector = InputInjector { [unowned self] in events.append($0) }

    override func setUp() {
        injector.display = CGRect(x: 0, y: 0, width: 1920, height: 1080)
    }

    func testTextReachesATextView() {
        injector.type("Hello 안녕하세요 😀👨‍👩‍👧\n둘째 줄\t끝")
        XCTAssertEqual(textViewContent(initial: ""), "Hello 안녕하세요 😀👨‍👩‍👧\n둘째 줄\t끝")
    }

    func testHangulCompositionSequence() {
        // What the iPhone keyboard sends for 한.
        injector.type("ㅎ")
        injector.press(KeyCode.delete, modifiers: [])
        injector.type("하")
        injector.press(KeyCode.delete, modifiers: [])
        injector.type("한")
        XCTAssertEqual(textViewContent(initial: ""), "한")
    }

    func testArrowAndShiftSelect() {
        injector.press(KeyCode.leftArrow, modifiers: .shift)
        injector.press(KeyCode.leftArrow, modifiers: .shift)
        injector.type("X")
        XCTAssertEqual(textViewContent(initial: "abcd"), "abX")
    }

    func testShortcutPressesAndReleasesModifiers() {
        injector.press(8, modifiers: [.command, .shift])
        let codes = events.map { $0.getIntegerValueField(.keyboardEventKeycode) }
        XCTAssertEqual(codes, [56, 55, 8, 8, 55, 56])
        XCTAssertTrue(events[2].flags.isSuperset(of: [.maskCommand, .maskShift]))
        XCTAssertTrue(events[5].flags.isDisjoint(with: [.maskCommand, .maskShift]))
        XCTAssertEqual(NSEvent(cgEvent: events[2])?.charactersIgnoringModifiers?.lowercased(), "c")
    }

    /// macOS reacts to the dedicated keys only when they carry the fn flag.
    func testDedicatedKeysCarryTheFunctionFlag() {
        for code in [KeyCode.missionControl, KeyCode.spotlight] {
            events = []
            injector.press(code, modifiers: [])
            XCTAssertEqual(events.count, 2)
            XCTAssertTrue(events.allSatisfy { $0.flags.contains(.maskSecondaryFn) }, "\(code)")
        }
    }

    func testPointerStaysInsideTheDisplay() {
        injector.movePointer(dx: 1e300, dy: -1e300)
        XCTAssertEqual(events.last?.location, CGPoint(x: 1919, y: 0))
        injector.movePointer(dx: -19, dy: 30)
        XCTAssertEqual(events.last?.location, CGPoint(x: 1900, y: 30))
    }

    func testDirectTouchPlacesThePointer() {
        injector.placePointer(x: 0.5, y: 0.25)
        XCTAssertEqual(events.last?.location, CGPoint(x: 960, y: 270))
        injector.button(.left, isDown: true, modifiers: [])
        XCTAssertEqual(events.last?.location, CGPoint(x: 960, y: 270))
        injector.placePointer(x: 7, y: -.infinity)
        XCTAssertEqual(events.last?.location, CGPoint(x: 1919, y: 0))
        XCTAssertEqual(events.last?.type, .leftMouseDragged)
    }

    func testDoubleClickAndDrag() {
        injector.movePointer(dx: -1e6, dy: -1e6)
        for _ in 1...2 {
            injector.button(.left, isDown: true, modifiers: [])
            injector.button(.left, isDown: false, modifiers: [])
        }
        XCTAssertEqual(events.suffix(4).map { $0.getIntegerValueField(.mouseEventClickState) }, [1, 1, 2, 2])

        injector.button(.left, isDown: true, modifiers: .command)
        injector.movePointer(dx: 50, dy: 0)
        XCTAssertEqual(events.last?.type, .leftMouseDragged)
        XCTAssertTrue(events[events.count - 2].flags.contains(.maskCommand))
    }

    func testDisconnectReleasesTheButton() async {
        injector.button(.left, isDown: true, modifiers: [])
        injector.reset()
        XCTAssertEqual(events.last?.type, .leftMouseUp)
    }

    func testScrollKeepsFractions() {
        for _ in 1...10 { injector.scroll(dx: 0, dy: 0.25) }
        let total = events.reduce(0) { $0 + $1.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) }
        XCTAssertEqual(total, 2)
    }

    /// Runs the captured key events through a real text view.
    private func textViewContent(initial: String) -> String {
        MainActor.assumeIsolated {
            let window = NSWindow(
                contentRect: CGRect(x: 0, y: 0, width: 300, height: 200), styleMask: [], backing: .buffered, defer: true
            )
            let view = NSTextView(frame: window.contentLayoutRect)
            window.contentView = view
            view.string = initial
            view.setSelectedRange(NSRange(location: (initial as NSString).length, length: 0))
            for event in events {
                if let key = delivered(event) { view.interpretKeyEvents([key]) }
            }
            return view.string
        }
    }

    /// Key event without the internal flag that text views ignore only inside a running app.
    private func delivered(_ event: CGEvent) -> NSEvent? {
        guard let raw = NSEvent(cgEvent: event), raw.type == .keyDown else { return nil }
        return NSEvent.keyEvent(
            with: .keyDown, location: .zero,
            modifierFlags: raw.modifierFlags.intersection([.command, .shift, .option, .control, .numericPad, .function]),
            timestamp: raw.timestamp, windowNumber: 0, context: nil, characters: raw.characters ?? "",
            charactersIgnoringModifiers: raw.charactersIgnoringModifiers ?? "", isARepeat: false, keyCode: raw.keyCode
        )
    }
}
