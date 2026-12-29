import RemoteKit
import XCTest

/// Checks what the iPhone app sends. Uses a fake Mac, so nothing is typed or clicked on this one.
@MainActor
final class InputTests: XCTestCase {
    private var mac: FakeMac!
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        mac = try FakeMac()
        app = XCUIApplication()
        launch(confirmsOwner: false)
    }

    func testScreenRotation() {
        XCUIDevice.shared.orientation = .portrait
        let screen = openSession()
        let rotate = app.buttons["화면 회전"]
        XCTAssertLessThan(screen.frame.width, screen.frame.height)

        rotate.tap()
        XCTAssertGreaterThan(screen.frame.width, screen.frame.height)
        capture("landscape")
        screen.tap()
        XCTAssertEqual(mac.takeInput(), click(.left))

        rotate.tap()
        XCTAssertLessThan(screen.frame.width, screen.frame.height)
        capture("portrait")
        screen.tap()
        XCTAssertEqual(mac.takeInput(), click(.left))
        XCTAssertEqual(mac.connections, 1)
    }

    func testRotationWithKeyboard() throws {
        XCUIDevice.shared.orientation = .portrait
        mac.initialPointer = CGPoint(x: 0.5, y: 0.9)
        let screen = openDirectSession()
        openKeyboard()
        let rotate = app.buttons["화면 회전"]
        rotate.tap()
        XCTAssertGreaterThan(screen.frame.width, screen.frame.height)
        XCTAssertTrue(app.keyboards.firstMatch.exists)

        // The pointer near the bottom of the Mac must remain in the visible part of the picture.
        let x = screen.frame.midX - 150
        let top = try XCTUnwrap(tap(x, 12))
        let bottom = try XCTUnwrap(tap(x, rotate.frame.minY - 14))
        XCTAssertLessThan(top.y, mac.initialPointer.y)
        XCTAssertGreaterThan(bottom.y, mac.initialPointer.y)

        // Closing the keyboard should reveal more of the picture at the same scale.
        app.buttons["키보드 닫기"].tap()
        let y = rotate.frame.minY / 2
        let left = try XCTUnwrap(tap(x, y))
        let right = try XCTUnwrap(tap(screen.frame.midX + 150, y))
        XCTAssertEqual(left.x, bottom.x, accuracy: 0.003)
        XCTAssertEqual(left.x + right.x, 1, accuracy: 0.01)
        XCTAssertGreaterThan(right.x, left.x)
        XCTAssertEqual(left.y, 0.5, accuracy: 0.02)
        rotate.tap()
    }

    func testGestures() throws {
        let screen = openSession()

        screen.tap()
        XCTAssertEqual(mac.takeInput(), click(.left))

        try TwoFingers.tap(at: CGPoint(x: 200, y: 400))
        XCTAssertEqual(mac.takeInput(), click(.right))

        let start = screen.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
        let end = start.withOffset(CGVector(dx: 120, dy: 0))
        start.press(forDuration: 0, thenDragTo: end)
        let moved = distance(mac.takeInput())
        // 120 iPhone points at 402 points per 1920 Mac points, times a gain between 1 and 2.
        XCTAssertGreaterThan(moved.x, 400)
        XCTAssertLessThan(moved.x, 1200)
        XCTAssertLessThan(abs(moved.y), 30)

        start.press(forDuration: 0.8, thenDragTo: end)
        let drag = mac.takeInput()
        XCTAssertEqual(drag.first, .button(.left, isDown: true, modifiers: []))
        XCTAssertEqual(drag.last, .button(.left, isDown: false, modifiers: []))
        XCTAssertGreaterThan(distance(drag).x, 400)

        try TwoFingers.drag(from: CGPoint(x: 200, y: 200), by: CGVector(dx: 0, dy: 400))
        sleep(2)
        let scroll = mac.takeInput()
        let scrolled = scroll.reduce(0.0) { if case .scroll(_, let dy) = $1 { $0 + dy } else { $0 } }
        // Fingers cover about 1900 Mac points. Momentum after lifting them adds more.
        XCTAssertGreaterThan(scrolled, 2200)
        XCTAssertTrue(scroll.allSatisfy { if case .scroll = $0 { true } else { false } })
    }

    func testDirectTouch() throws {
        let screen = openDirectSession()
        let origin = screen.coordinate(withNormalizedOffset: .zero)

        // The Mac screen is as wide as the iPhone and 1080/1920 of that high.
        let width = screen.frame.width
        let middle = screen.frame.height / 2 - 40
        let left = try XCTUnwrap(tap(100, middle))
        let right = try XCTUnwrap(tap(300, middle + 50))
        XCTAssertEqual(left.x, 100 / width, accuracy: 0.01)
        XCTAssertEqual(right.x, 300 / width, accuracy: 0.01)
        XCTAssertEqual(right.y - left.y, 50 / (width * 1080 / 1920), accuracy: 0.01)
        XCTAssertNil(tap(200, 120), "Touches beside the Mac screen must be ignored")

        let start = origin.withOffset(CGVector(dx: 200, dy: middle))
        start.press(forDuration: 0, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -80)))
        let swipe = mac.takeInput()
        guard case .placePointer(let x, _)? = swipe.first else { return XCTFail("\(swipe)") }
        XCTAssertEqual(x, 200 / width, accuracy: 0.02)
        XCTAssertTrue(swipe.dropFirst().allSatisfy { if case .scroll = $0 { true } else { false } })
        XCTAssertGreaterThan(swipe.count, 1)
        sleep(2)
        _ = mac.takeInput()

        screen.pinch(withScale: 3, velocity: 3)
        XCTAssertEqual(mac.takeInput(), [], "Zooming must not reach the Mac")
        let zoomedLeft = try XCTUnwrap(tap(100, middle))
        let zoomedRight = try XCTUnwrap(tap(300, middle))
        XCTAssertLessThan(zoomedRight.x - zoomedLeft.x, 0.3)

        try TwoFingers.drag(from: CGPoint(x: 150, y: middle), by: CGVector(dx: 100, dy: 0))
        XCTAssertEqual(mac.takeInput(), [], "Moving the view must not reach the Mac")
        XCTAssertLessThan(try XCTUnwrap(tap(100, middle)).x, zoomedLeft.x - 0.03)

        // The view is panned away from the pointer. Rotation should keep the same part of the Mac in view.
        let center = try XCTUnwrap(tap(width / 2, middle))
        let rotate = app.buttons["화면 회전"]
        rotate.tap()
        XCTAssertGreaterThan(screen.frame.width, screen.frame.height)
        let rotated = try XCTUnwrap(tap(screen.frame.midX, rotate.frame.minY / 2))
        XCTAssertEqual(rotated.x, center.x, accuracy: 0.02)
        rotate.tap()
    }

    /// Choices were lost when the menu content changed while the menu was open.
    func testEveryMenuChoiceArrives() throws {
        _ = openSession()
        var missing: [Int] = []
        for attempt in 1...20 {
            app.buttons["더 보기"].tap()
            let item = app.buttons["Mission Control"].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 3))
            // Taps at different moments relative to the regular updates of the connection.
            Thread.sleep(forTimeInterval: Double(attempt % 10) * 0.1)
            item.tap()
            if mac.nextInput() != [.key(code: KeyCode.missionControl, modifiers: [])] {
                missing.append(attempt)
                if item.exists { app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.2)).tap() }
                _ = mac.nextInput()
            }
        }
        XCTAssertEqual(missing, [], "Lost menu choices")
    }

    func testSlowNetworkIsShown() throws {
        _ = openSession()
        let warning = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '네트워크가 느립니다'")).firstMatch
        sleep(3)
        XCTAssertFalse(warning.exists)
        mac.pongDelay = 0.4...0.5
        XCTAssertTrue(warning.waitForExistence(timeout: 8))
        capture("slow")
        mac.pongDelay = 0.01...0.02
        XCTAssertTrue(warning.waitForNonExistence(timeout: 12))
    }

    func testMenuShortcutsAndClipboard() throws {
        _ = openSession()
        choose("Mission Control")
        XCTAssertEqual(mac.nextInput(), [.key(code: KeyCode.missionControl, modifiers: [])])
        app.buttons["시프트"].tap()
        choose("맥 화면 잠그기")
        XCTAssertEqual(mac.nextInput(), [.key(code: KeyCode.q, modifiers: [.control, .command])])

        choose("맥에서 복사해 오기")
        XCTAssertTrue(app.staticTexts["iPhone에 복사했습니다: 맥에서 복사한 글"].waitForExistence(timeout: 3))
        capture("notice")
        XCTAssertEqual(mac.takeInput(), [.copySelection])
        choose("iPhone에서 붙여넣기")
        XCTAssertEqual(mac.nextInput(), [.paste("맥에서 복사한 글")])
    }

    func testClipboardNeedsARequest() throws {
        _ = openSession()
        mac.sendClipboard("요청하지 않은 글")
        XCTAssertFalse(app.staticTexts["iPhone에 복사했습니다: 요청하지 않은 글"].waitForExistence(timeout: 2))
        choose("iPhone에서 붙여넣기")
        XCTAssertNotEqual(mac.nextInput(), [.paste("요청하지 않은 글")])
    }

    func testComposer() throws {
        _ = openSession()
        choose("문장 작성")
        let field = app.textFields["맥에 입력할 문장"].firstMatch
        let editor = field.waitForExistence(timeout: 3) ? field : app.textViews.firstMatch
        editor.typeText("첫 줄\n둘째 줄")
        capture("composer")
        app.buttons["취소"].tap()
        choose("문장 작성")
        // The app remembers this switch.
        let pressesReturn = app.switches["보낸 뒤 Return 누르기"]
        if pressesReturn.value as? String == "0" { pressesReturn.switches.firstMatch.tap() }
        app.buttons["보내기"].tap()
        XCTAssertEqual(mac.nextInput(), [.paste("첫 줄\n둘째 줄"), .key(code: KeyCode.returnKey, modifiers: [])])
    }

    func testSoundCanBeSwitched() throws {
        _ = openSession()
        choose("맥 소리 듣기")
        sleep(6)
        XCTAssertEqual(mac.takeInput(), [.setAudio(isOn: true)])
        mac.dropConnection()
        sleep(3)
        XCTAssertEqual(mac.takeInput(), [.setAudio(isOn: true)], "Sound must continue after reconnecting")
        choose("맥 소리 듣기")
        XCTAssertEqual(mac.nextInput(), [.setAudio(isOn: false)])
    }

    func testKeysAndShortcuts() throws {
        _ = openSession()
        app.buttons["이스케이프"].tap()
        XCTAssertEqual(mac.takeInput(), [.key(code: KeyCode.escape, modifiers: [])])

        app.buttons["커맨드"].tap()
        XCTAssertTrue(app.buttons["커맨드"].isSelected)
        app.buttons["탭"].tap()
        XCTAssertEqual(mac.takeInput(), [.key(code: KeyCode.tab, modifiers: .command)])
        XCTAssertFalse(app.buttons["커맨드"].isSelected)

        openKeyboard()
        switchKeyboard(toKey: "c")
        for key in ["m", "a", "c"] { app.keyboards.keys[key].tap() }
        XCTAssertEqual(mac.takeInput(), [.text("m"), .text("a"), .text("c")])

        // The iPhone would turn this into a period, which is wrong for passwords and commands.
        app.keyboards.keys[" "].tap()
        app.keyboards.keys[" "].tap()
        XCTAssertEqual(mac.takeInput(), [.text(" "), .text(" ")])

        app.buttons["커맨드"].tap()
        app.keyboards.keys["c"].tap()
        XCTAssertEqual(mac.takeInput(), [.key(code: 8, modifiers: .command)])
    }

    func testKoreanTyping() throws {
        let screen = openSession()
        openKeyboard()
        switchKeyboard(toKey: "ㅎ")
        for key in ["ㅎ", "ㅏ", "ㄴ", "ㄱ", "ㅡ", "ㄹ", "ㅇ", "ㅣ"] { app.keyboards.keys[key].tap() }
        let messages = mac.takeInput()
        XCTAssertEqual(typedText(messages), "한글이", "\(messages)")

        app.buttons["커맨드"].tap()
        app.keyboards.keys["ㅊ"].tap()
        XCTAssertEqual(mac.takeInput(), [.key(code: 8, modifiers: .command)])

        // After a click the cursor is elsewhere. The next letter must not replace the previous syllable.
        app.keyboards.keys["ㄱ"].tap()
        app.keyboards.keys["ㅏ"].tap()
        _ = mac.takeInput()
        screen.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()
        app.keyboards.keys["ㄴ"].tap()
        XCTAssertEqual(mac.takeInput(), click(.left) + [.text("ㄴ")])

        // The delete key takes back one letter of a syllable that is still being composed.
        app.buttons["이스케이프"].tap()
        _ = mac.takeInput()
        for key in ["ㄱ", "ㅡ", "ㄹ"] { app.keyboards.keys[key].tap() }
        deleteKey.tap()
        XCTAssertEqual(typedText(mac.takeInput()), "그")
    }

    func testHoldingDeleteKeepsDeleting() throws {
        _ = openSession()
        openKeyboard()
        for key in ["c", "ㅎ"] {
            switchKeyboard(toKey: key)
            app.keyboards.keys[key].tap()
            _ = mac.takeInput()
            deleteKey.press(forDuration: 3)
            let input = mac.nextInput()
            XCTAssertTrue(input.allSatisfy { $0 == .key(code: KeyCode.delete, modifiers: []) }, "\(input)")
            // More than was typed, because the Mac may hold text that the iPhone does not know.
            XCTAssertGreaterThan(input.count, 10, key)
        }
    }

    func testReconnectsAfterConnectionLoss() throws {
        let screen = openSession()
        mac.dropConnection()
        sleep(3)
        screen.tap()
        XCTAssertEqual(mac.takeInput(), click(.left))
    }

    func testOtherDeviceTakesOver() throws {
        _ = openSession()
        mac.replaceWithOtherDevice()
        XCTAssertTrue(app.staticTexts["다른 기기가 이 맥에 연결했습니다"].waitForExistence(timeout: 3))
        sleep(4)
        XCTAssertEqual(mac.connections, 1, "Reconnecting would interrupt the other device")

        // Coming back to the app shows that the user wants to use this iPhone again.
        XCUIDevice.shared.press(.home)
        sleep(1)
        app.activate()
        XCTAssertTrue(app.staticTexts["다른 기기가 이 맥에 연결했습니다"].waitForNonExistence(timeout: 5))
        XCTAssertEqual(mac.connections, 2)
    }

    func testStoppedMacAppIsExplained() throws {
        let link = PairingInfo(name: "Fake Mac", hosts: ["127.0.0.1"], port: 1, key: mac.key).url
        open(link)
        XCTAssertTrue(app.staticTexts["맥이 접속을 받지 않습니다"].waitForExistence(timeout: 10))
    }

    func testRevokedKeyIsExplained() throws {
        open(mac.link(key: SecureTransport.makeKey()))
        XCTAssertTrue(app.staticTexts["페어링이 해제되었습니다"].waitForExistence(timeout: 10))
    }

    func testFaceIDProtectsTheMac() throws {
        add(mac.link())
        SimulatedFaceID.setEnrolled(true)
        defer { SimulatedFaceID.setEnrolled(false) }
        launch(confirmsOwner: true)
        XCTAssertTrue(app.switches["접속할 때 Face ID 확인"].waitForExistence(timeout: 5))
        capture("home")
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")

        savedMac.tap()
        let allow = system.alerts.buttons.matching(NSPredicate(format: "label IN {'허용', 'Allow', 'OK', '확인'}")).firstMatch
        if allow.waitForExistence(timeout: 3) { allow.tap() }
        sleep(2)
        SimulatedFaceID.present(matching: false)
        sleep(2)
        capture("rejected")
        XCTAssertFalse(app.buttons["연결 종료"].exists)
        system.buttons.matching(NSPredicate(format: "label IN {'취소', 'Cancel'}")).firstMatch.tap()
        XCTAssertFalse(app.buttons["연결 종료"].waitForExistence(timeout: 2))

        savedMac.tap()
        sleep(2)
        SimulatedFaceID.present(matching: true)
        XCTAssertTrue(app.buttons["연결 종료"].waitForExistence(timeout: 5))

        // A short trip to another app continues without a check, a long one does not.
        let screen = app.otherElements["맥 화면"]
        for (seconds, needsCheck) in [(5, false), (62, true)] {
            XCUIDevice.shared.press(.home)
            Thread.sleep(forTimeInterval: Double(seconds))
            _ = mac.takeInput()
            app.activate()
            sleep(3)
            if needsCheck {
                capture("covered")
                screen.tap()
                XCTAssertEqual(mac.takeInput(), [], "The Mac must stay unreachable until the owner is confirmed")
                SimulatedFaceID.present(matching: true)
                sleep(3)
            }
            screen.tap()
            XCTAssertEqual(mac.takeInput(), click(.left))
        }

        // Another key for the same address could belong to another Mac.
        launch(confirmsOwner: true, scanned: mac.link(key: SecureTransport.makeKey()))
        XCTAssertTrue(app.alerts["등록된 맥의 키를 바꿀까요?"].waitForExistence(timeout: 5))
        capture("replace")
        app.alerts.buttons["바꾸기"].tap()
        sleep(2)
        SimulatedFaceID.present(matching: false)
        sleep(2)
        system.buttons.matching(NSPredicate(format: "label IN {'취소', 'Cancel'}")).firstMatch.tap()
        launch(confirmsOwner: false)
        savedMac.tap()
        XCTAssertTrue(app.staticTexts["Fake Mac에 연결하는 중"].waitForNonExistence(timeout: 10))
        screen.tap()
        XCTAssertEqual(mac.takeInput(), click(.left), "The saved key must stay")
    }

    func testMacStaysClosedWithoutPasscode() throws {
        add(mac.link())
        launch(confirmsOwner: true, hasNoPasscode: true)
        savedMac.tap()
        XCTAssertTrue(app.alerts["iPhone 암호가 필요합니다"].waitForExistence(timeout: 5))
        capture("passcode")
        app.alerts.buttons.firstMatch.tap()
        XCTAssertFalse(app.buttons["연결 종료"].waitForExistence(timeout: 2))
        XCTAssertEqual(mac.connections, 0)

        // Deleting it would make room for another Mac under the same name.
        savedMac.swipeLeft()
        app.buttons["삭제"].tap()
        XCTAssertTrue(app.alerts["iPhone 암호가 필요합니다"].waitForExistence(timeout: 5))
        app.alerts.buttons.firstMatch.tap()
        XCTAssertTrue(savedMac.exists)
    }

    // MARK: Helpers

    /// `scanned` stands in for a QR code, which the simulator cannot scan.
    private func launch(confirmsOwner: Bool, hasNoPasscode: Bool = false, scanned: URL? = nil) {
        app.launchArguments = [
            "-didShowGestureGuide", "YES", "-pointerMode", "trackpad", "-confirmsOwner", confirmsOwner ? "YES" : "NO",
            "-hasNoPasscode", hasNoPasscode ? "YES" : "NO",
        ]
        app.launchEnvironment["PAIRING_LINK"] = scanned?.absoluteString
        app.launch()
    }

    private var savedMac: XCUIElement {
        app.cells.containing(.staticText, identifier: "Fake Mac").firstMatch
    }

    private func choose(_ item: String) {
        app.buttons["더 보기"].tap()
        let button = app.buttons[item].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 3), item)
        button.tap()
    }

    private func openDirectSession() -> XCUIElement {
        let screen = openSession()
        app.buttons["더 보기"].tap()
        capture("menu")
        app.buttons.containing(NSPredicate(format: "label BEGINSWITH '조작 방식'")).firstMatch.tap()
        app.buttons["직접 터치"].tap()
        return screen
    }

    private func tap(_ x: Double, _ y: Double) -> CGPoint? {
        let origin = app.otherElements["맥 화면"].coordinate(withNormalizedOffset: .zero)
        origin.withOffset(CGVector(dx: x, dy: y)).tap()
        let input = mac.takeInput()
        guard case .placePointer(let x, let y)? = input.first else { return nil }
        XCTAssertEqual(Array(input.dropFirst()), click(.left))
        return CGPoint(x: x, y: y)
    }

    private func openSession() -> XCUIElement {
        open(mac.link())
        XCTAssertTrue(app.staticTexts["화면을 불러오는 중"].waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Fake Mac에 연결하는 중"].waitForNonExistence(timeout: 10))
        return app.otherElements["맥 화면"]
    }

    private func add(_ link: URL) {
        launch(confirmsOwner: false, scanned: link)
        // The simulator still knows the fake Mac of the previous test, which had another key.
        let replace = app.alerts.buttons["바꾸기"]
        if replace.waitForExistence(timeout: 2) { replace.tap() }
        XCTAssertTrue(savedMac.waitForExistence(timeout: 5))
    }

    private func open(_ link: URL) {
        add(link)
        savedMac.tap()
        XCTAssertTrue(app.buttons["연결 종료"].waitForExistence(timeout: 5))
    }

    private var deleteKey: XCUIElement {
        app.keyboards.keys.matching(NSPredicate(format: "label IN {'delete', 'Delete', '삭제'}")).firstMatch
    }

    private func openKeyboard() {
        app.buttons["키보드 열기"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        let introduction = app.buttons["Continue"].firstMatch
        if introduction.waitForExistence(timeout: 2) { introduction.tap() }
    }

    private func switchKeyboard(toKey key: String) {
        for _ in 0..<4 where !app.keyboards.keys[key].exists {
            let globe = app.buttons.matching(
                NSPredicate(format: "label IN %@", ["Next keyboard", "다음 키보드"])
            ).firstMatch
            if globe.waitForExistence(timeout: 2) { globe.tap() }
            sleep(1)
        }
        XCTAssertTrue(app.keyboards.keys[key].exists, "Add the English and Korean keyboards in the simulator")
    }

    private func click(_ button: PointerButton) -> [ClientMessage] {
        [.button(button, isDown: true, modifiers: []), .button(button, isDown: false, modifiers: [])]
    }

    private func distance(_ messages: [ClientMessage]) -> CGPoint {
        messages.reduce(into: .zero) {
            if case .movePointer(let dx, let dy) = $1 {
                $0.x += dx
                $0.y += dy
            }
        }
    }

    /// Text that a Mac document would contain after these messages.
    private func typedText(_ messages: [ClientMessage]) -> String {
        messages.reduce(into: "") {
            switch $1 {
            case .text(let text): $0 += text
            case .key(code: KeyCode.delete, modifiers: []): _ = $0.popLast()
            default: break
            }
        }
    }
}
