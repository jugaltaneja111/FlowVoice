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
        host.launch()
        let field = host.descendants(matching: .any)["field"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        field.tap()
        sleep(4)
        picture("1 keyboard")
        print("MIC tree before:\n\(host.debugDescription)")
        let mic = host.buttons["Dictate"].firstMatch
        for _ in 0..<4 where !mic.exists {
            let next = host.buttons["Next keyboard"].firstMatch
            if next.exists { next.tap() }
            sleep(2)
        }
        XCTAssertTrue(mic.exists, "The FlowVoice keyboard is not showing")
        guard mic.exists else { return }
        mic.tap()
        for second in 1...10 {
            Thread.sleep(forTimeInterval: 0.6)
            print("MIC \(second): host=\(host.state.rawValue) flow=\(flow.state.rawValue) mic=\(mic.exists) label=\(host.staticTexts.allElementsBoundByIndex.map(\.label))")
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
        for second in 1...4 {
            print("MIC back \(second): labels=\(host.staticTexts.allElementsBoundByIndex.map(\.label)) mic=\(mic.exists)")
            picture("4 back \(second)")
            sleep(2)
        }
    }
}
