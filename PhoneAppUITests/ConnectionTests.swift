import XCTest

/// Connects to a real Mac app. Pass its pairing link in the TEST_RUNNER_PAIRING_LINK environment variable.
/// The test moves the pointer but never clicks or types.
final class ConnectionTests: XCTestCase {
    @MainActor
    func testPairConnectAndNavigate() throws {
        let link = try XCTUnwrap(
            ProcessInfo.processInfo.environment["PAIRING_LINK"].flatMap(URL.init(string:)),
            "TEST_RUNNER_PAIRING_LINK is missing"
        )
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-confirmsOwner", "NO"]
        app.launch()
        capture("1-home")

        app.buttons["맥 추가"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["맥 추가"].waitForExistence(timeout: 5))
        sleep(1)
        capture("1-add")
        app.buttons["취소"].tap()

        app.open(link)
        let confirm = app.alerts.buttons["추가"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        capture("2-confirm")
        confirm.tap()

        let mac = app.cells.firstMatch
        XCTAssertTrue(mac.waitForExistence(timeout: 5))
        capture("3-list")
        mac.tap()

        // The guide opens when the first picture arrives.
        let guide = app.navigationBars["트랙패드처럼 사용하세요"]
        XCTAssertTrue(guide.waitForExistence(timeout: 15), "No picture arrived")
        capture("4-guide")
        guide.buttons["확인"].tap()
        XCTAssertTrue(guide.waitForNonExistence(timeout: 5))

        let screen = app.otherElements["맥 화면"]
        XCTAssertTrue(screen.waitForExistence(timeout: 5))
        capture("5-portrait")

        let center = screen.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        center.press(forDuration: 0, thenDragTo: screen.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.55)))
        capture("6-moved")
        screen.pinch(withScale: 3, velocity: 3)
        capture("7-zoomed")

        app.buttons["키보드 열기"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        capture("8-keyboard")
        app.buttons["키보드 닫기"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))

        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)
        capture("9-landscape")
        XCUIDevice.shared.orientation = .portrait

        XCUIDevice.shared.press(.home)
        sleep(2)
        app.activate()
        XCTAssertTrue(app.staticTexts["다시 연결하는 중"].waitForNonExistence(timeout: 10))
        capture("10-returned")
        app.buttons["연결 종료"].tap()
        XCTAssertTrue(mac.waitForExistence(timeout: 5))
    }
}
