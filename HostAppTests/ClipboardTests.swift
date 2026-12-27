import AppKit
import RemoteKit
import XCTest

/// Uses a private pasteboard and leaves the real clipboard alone.
final class ClipboardTests: XCTestCase {
    private let pasteboard = NSPasteboard.withUniqueName()

    override func tearDown() {
        pasteboard.releaseGlobally()
    }

    func testTextRoundTrip() {
        Clipboard.write("첫 줄\n둘째 줄 😀", to: pasteboard)
        XCTAssertEqual(Clipboard.text(from: pasteboard), "첫 줄\n둘째 줄 😀")
    }

    func testPasswordsAreNotHandedOver() {
        pasteboard.clearContents()
        pasteboard.setString("secret", forType: .string)
        pasteboard.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        XCTAssertNil(Clipboard.text(from: pasteboard))
    }

    func testEmptyAndOversizedContentIsIgnored() {
        pasteboard.clearContents()
        XCTAssertNil(Clipboard.text(from: pasteboard))
        Clipboard.write(String(repeating: "가", count: RemoteProtocol.maxClipboardLength / 3 + 1), to: pasteboard)
        XCTAssertNil(Clipboard.text(from: pasteboard))
    }
}
