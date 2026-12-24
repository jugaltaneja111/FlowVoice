import XCTest

final class MicTests: XCTestCase {
    private func picture(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testMicrophoneButton() {
        continueAfterFailure = true
        let host = XCUIApplication(bundleIdentifier: "com.jugaltaneja.michost")
        let flow = XCUIApplication(bundleIdentifier: "com.jugaltaneja.flowvoice")
        let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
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
