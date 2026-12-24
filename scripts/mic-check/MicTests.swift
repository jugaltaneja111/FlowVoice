import XCTest

final class MicTests: XCTestCase {
    private func picture(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Turns on Allow Full Access in the Settings app, as a person does.
    private func allowFullAccess(_ board: XCUIApplication) {
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.launch()
        for name in ["General", "Keyboard", "Keyboards", "FlowVoice"] {
            let found = settings.descendants(matching: .any).matching(NSPredicate(
                format: "(elementType == %d OR elementType == %d OR elementType == %d) AND (label == %@ OR label BEGINSWITH %@)",
                XCUIElement.ElementType.button.rawValue, XCUIElement.ElementType.cell.rawValue, XCUIElement.ElementType.staticText.rawValue,
                name, name + ","))
            _ = found.firstMatch.waitForExistence(timeout: 10)
            for _ in 0..<5 where !found.allElementsBoundByIndex.contains(where: \.isHittable) {
                settings.swipeUp(velocity: .slow)
            }
            // The last one is in the page itself; an earlier one can be a title or a back button.
            guard let item = found.allElementsBoundByIndex.last(where: \.isHittable) else {
                picture("0 no \(name)")
                print("MIC 0: no \(name)\n\(settings.debugDescription)")
                return
            }
            item.tap()
            sleep(2)
        }
        let access = settings.switches.matching(NSPredicate(format: "label CONTAINS 'Full Access'")).firstMatch
        _ = access.waitForExistence(timeout: 8)
        for attempt in 0..<6 where access.exists && access.value as? String != "1" {
            let inner = access.switches.firstMatch
            if attempt % 3 == 0, inner.exists { inner.tap() }
            else { access.coordinate(withNormalizedOffset: CGVector(dx: attempt % 3 == 1 ? 0.5 : 0.88, dy: 0.5)).tap() }
            sleep(2)
            picture("0 after press \(attempt)")
            for owner in [settings, board] where owner.buttons["Allow"].exists { owner.buttons["Allow"].firstMatch.tap(); break }
            sleep(2)
            print("MIC 0: press \(attempt) switch=\(access.frame) inner=\(inner.exists) value=\(String(describing: access.value))")
        }
        print("MIC 0: Full Access=\(access.exists ? String(describing: access.value) : "no switch")")
        picture("0 settings")
        if !access.exists { print(settings.debugDescription) }
        settings.terminate()
    }

    func testMicrophoneButton() {
        continueAfterFailure = true
        let host = XCUIApplication(bundleIdentifier: "com.jugaltaneja.michost")
        let flow = XCUIApplication(bundleIdentifier: "com.jugaltaneja.flowvoice")
        let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        allowFullAccess(board)
        // A slow simulator needs a few tries to load the keyboard; until then iOS shows Apple's.
        let menu = host.buttons["Keyboard options"].firstMatch
        for attempt in 1...4 where !menu.exists {
            host.terminate()
            host.launch()
            let field = host.descendants(matching: .any)["field"].firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 20))
            sleep(3)
            if !menu.exists {
                let next = host.buttons["Next keyboard"].firstMatch
                if next.exists { next.tap() }
                _ = menu.waitForExistence(timeout: 8)
            }
            print("MIC 0: attempt \(attempt) FlowVoice=\(menu.exists)")
        }
        let field = host.descendants(matching: .any)["field"].firstMatch
        sleep(4)
        picture("1 keyboard")
        print("MIC tree before:\n\(host.debugDescription)")
        XCTAssertTrue(menu.exists, "The FlowVoice keyboard is not showing")
        // Apple's own key has the same name, and the identifier "dictation".
        let mic = host.buttons.matching(NSPredicate(format: "label == 'Dictate' AND identifier != 'dictation'")).firstMatch
        guard menu.exists, mic.exists else { return XCTFail("No microphone button") }
        print("MIC 0: button at \(mic.frame)")
        mic.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        for second in 1...10 {
            Thread.sleep(forTimeInterval: 0.6)
            print("MIC \(second): host=\(host.state.rawValue) flow=\(flow.state.rawValue) mic=\(mic.exists) keyboard=\(host.keyboards.firstMatch.exists)")
            picture("2 after \(second)")
            for title in ["Open", "Allow", "OK"] where board.buttons[title].exists {
                print("MIC alert \(board.alerts.firstMatch.label)")
                board.buttons[title].tap()
            }
        }
        print("MIC tree after:\n\(host.state == .runningForeground ? host.debugDescription : flow.debugDescription)")
        host.activate()
        sleep(3)
        picture("3 back")
        if !host.keyboards.firstMatch.exists { field.tap(); sleep(3) }
        print("MIC tree back:\n\(host.debugDescription)")
        for second in 1...4 {
            print("MIC back \(second): mic=\(mic.exists)")
            picture("4 back \(second)")
            sleep(2)
        }
    }
}
