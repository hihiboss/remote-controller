import AppKit
import Carbon.HIToolbox
import RemoteKit

/// Turns iPhone input into macOS events. Used from the server queue only.
final class InputInjector {
    var display: CGRect = CGDisplayBounds(CGMainDisplayID())

    private let source = CGEventSource(stateID: .privateState)
    private let post: (CGEvent) -> Void
    private var position = CGPoint.zero
    private var lastMove = Date.distantPast
    private var pressed: Set<PointerButton> = []
    private var lastPress: (button: PointerButton, date: Date, position: CGPoint, count: Int)?
    private var scrollRemainder = CGPoint.zero
    private var replacedInputSource: TISInputSource?

    init(post: @escaping (CGEvent) -> Void = { $0.post(tap: .cghidEventTap) }) {
        self.post = post
    }

    /// Pointer position in the display, from (0, 0) to (1, 1).
    var normalizedPointer: CGPoint {
        let location = systemPointer
        return CGPoint(
            x: min(max((location.x - display.minX) / display.width, 0), 1),
            y: min(max((location.y - display.minY) / display.height, 0), 1)
        )
    }

    func movePointer(dx: Double, dy: Double) {
        let start = currentPointer
        movePointer(to: CGPoint(x: start.x + dx, y: start.y + dy))
    }

    /// Takes a position in the display, from (0, 0) to (1, 1).
    func placePointer(x: Double, y: Double) {
        movePointer(to: CGPoint(x: display.minX + x * display.width, y: display.minY + y * display.height))
    }

    private func movePointer(to target: CGPoint) {
        let start = currentPointer
        position = CGPoint(
            x: min(max(target.x, display.minX), display.maxX - 1),
            y: min(max(target.y, display.minY), display.maxY - 1)
        )
        lastMove = Date()

        let type: CGEventType = pressed.contains(.left) ? .leftMouseDragged
            : pressed.contains(.right) ? .rightMouseDragged : .mouseMoved
        let event = CGEvent(
            mouseEventSource: source, mouseType: type, mouseCursorPosition: position,
            mouseButton: pressed.contains(.right) ? .right : .left
        )
        event?.setIntegerValueField(.mouseEventDeltaX, value: Int64((position.x - start.x).rounded()))
        event?.setIntegerValueField(.mouseEventDeltaY, value: Int64((position.y - start.y).rounded()))
        if !pressed.isEmpty, let lastPress {
            event?.setIntegerValueField(.mouseEventClickState, value: Int64(lastPress.count))
        }
        send(event)
    }

    func button(_ button: PointerButton, isDown: Bool, modifiers: KeyModifiers) {
        let location = currentPointer
        if isDown {
            pressed.insert(button)
            var count = 1
            if let last = lastPress, last.button == button,
               Date().timeIntervalSince(last.date) < NSEvent.doubleClickInterval,
               hypot(last.position.x - location.x, last.position.y - location.y) < 5 {
                count = last.count + 1
            }
            lastPress = (button, Date(), location, count)
        } else {
            guard pressed.remove(button) != nil else { return }
        }

        let type: CGEventType = switch (button, isDown) {
        case (.left, true): .leftMouseDown
        case (.left, false): .leftMouseUp
        case (.right, true): .rightMouseDown
        case (.right, false): .rightMouseUp
        }
        let event = CGEvent(
            mouseEventSource: source, mouseType: type, mouseCursorPosition: location,
            mouseButton: button == .left ? .left : .right
        )
        event?.setIntegerValueField(.mouseEventClickState, value: Int64(lastPress?.count ?? 1))
        event?.flags = modifiers.eventFlags
        send(event)
    }

    func scroll(dx: Double, dy: Double) {
        scrollRemainder.x += dx.clamped(to: -10_000...10_000)
        scrollRemainder.y += dy.clamped(to: -10_000...10_000)
        let x = scrollRemainder.x.rounded(.towardZero)
        let y = scrollRemainder.y.rounded(.towardZero)
        guard x != 0 || y != 0 else { return }
        scrollRemainder.x -= x
        scrollRemainder.y -= y
        send(CGEvent(
            scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2,
            wheel1: Int32(y), wheel2: Int32(x), wheel3: 0
        ))
    }

    func type(_ text: String) {
        useKeyboardLayout()
        for character in text {
            switch character {
            case "\n": press(KeyCode.returnKey, modifiers: [])
            case "\t": press(KeyCode.tab, modifiers: [])
            default:
                let units = Array(character.utf16)
                for isDown in [true, false] {
                    let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: isDown)
                    event?.flags = []
                    event?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                    send(event)
                }
            }
        }
    }

    /// Presses the modifier keys as well. The ⌘Tab switcher, for example, closes only when ⌘ is released.
    func press(_ code: UInt16, modifiers: KeyModifiers) {
        let keys = modifiers.keys
        var held: CGEventFlags = []
        for key in keys {
            held.insert(key.flag)
            sendModifier(key.code, isDown: true, flags: held)
        }
        for isDown in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: isDown)
            // Arrow keys carry flags of their own. Keep them.
            event?.flags.formUnion(held)
            send(event)
        }
        for key in keys.reversed() {
            held.remove(key.flag)
            sendModifier(key.code, isDown: false, flags: held)
        }
    }

    func copy() { press(UInt16(kVK_ANSI_C), modifiers: .command) }

    func paste() { press(UInt16(kVK_ANSI_V), modifiers: .command) }

    /// Leaves no button pressed and restores the input source when the iPhone disconnects.
    func reset() {
        for button in pressed { self.button(button, isDown: false, modifiers: []) }
        onMain {
            if let replacedInputSource { TISSelectInputSource(replacedInputSource) }
            replacedInputSource = nil
        }
    }

    /// Text Input Sources functions may only be called on the main thread.
    private func onMain<Result>(_ work: () -> Result) -> Result {
        Thread.isMainThread ? work() : DispatchQueue.main.sync(execute: work)
    }

    private var systemPointer: CGPoint {
        CGEvent(source: nil)?.location ?? CGPoint(x: display.midX, y: display.midY)
    }

    /// The system position lags behind posted events, so consecutive moves build on our own value.
    private var currentPointer: CGPoint {
        Date().timeIntervalSince(lastMove) < 0.3 ? position : systemPointer
    }

    private func send(_ event: CGEvent?) {
        if let event { post(event) }
    }

    private func sendModifier(_ code: UInt16, isDown: Bool, flags: CGEventFlags) {
        let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: isDown)
        event?.flags = flags
        send(event)
    }

    /// Input methods such as Korean 2-Set process key events themselves and would garble finished text.
    private func useKeyboardLayout() {
        let didSwitch = onMain { () -> Bool in
            guard let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
                  let type = TISGetInputSourceProperty(current, kTISPropertyInputSourceType),
                  Unmanaged<CFString>.fromOpaque(type).takeUnretainedValue() != kTISTypeKeyboardLayout,
                  let layout = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue()
            else { return false }
            if replacedInputSource == nil { replacedInputSource = current }
            return TISSelectInputSource(layout) == noErr
        }
        // The active app picks up the new input source asynchronously.
        if didSwitch { Thread.sleep(forTimeInterval: 0.08) }
    }
}

private extension KeyModifiers {
    var keys: [(code: UInt16, flag: CGEventFlags)] {
        var keys: [(UInt16, CGEventFlags)] = []
        if contains(.control) { keys.append((UInt16(kVK_Control), .maskControl)) }
        if contains(.option) { keys.append((UInt16(kVK_Option), .maskAlternate)) }
        if contains(.shift) { keys.append((UInt16(kVK_Shift), .maskShift)) }
        if contains(.command) { keys.append((UInt16(kVK_Command), .maskCommand)) }
        return keys
    }

    var eventFlags: CGEventFlags {
        keys.reduce(into: []) { $0.insert($1.flag) }
    }
}

private extension Double {
    func clamped(to range: ClosedRange<Double>) -> Double {
        isNaN ? 0 : min(max(self, range.lowerBound), range.upperBound)
    }
}
