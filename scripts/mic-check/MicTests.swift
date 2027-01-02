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

    /// A busy simulator can show Apple's keyboard when an app comes back. The dictation has to wait for ours.
    private func leaveAppleKeyboard(_ host: XCUIApplication) {
        let ours = ["Keyboard options", "Insert", "Close"].contains { host.buttons[$0].exists }
        let next = host.buttons["Next keyboard"].firstMatch
        if !ours, next.exists { print("MIC 0: Apple's keyboard came up"); next.tap() }
    }

    private func showKeyboard(_ host: XCUIApplication) -> XCUIElement {
        // A slow simulator needs a few tries to load the keyboard; until then iOS shows Apple's.
        let menu = host.buttons["Keyboard options"].firstMatch
        for attempt in 1...4 where !menu.exists {
            host.terminate()
            host.launch()
            let field = host.descendants(matching: .any)["field"].firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 20))
            sleep(3)
            if host.keyboards.count == 0, !menu.exists { field.tap(); sleep(2) }
            if !menu.exists {
                let next = host.buttons["Next keyboard"].firstMatch
                if next.exists { next.tap() }
                _ = menu.waitForExistence(timeout: 8)
            }
            print("MIC 0: attempt \(attempt) FlowVoice=\(menu.exists)")
        }
        return menu
    }

    /// Dictates through the app into several kinds of text box, and expects each dictation to be typed once.
    /// run.sh leaves a recording that the app takes for speech. TinyASR reads it.
    func testDictationArrives() {
        continueAfterFailure = true
        let host = XCUIApplication(bundleIdentifier: "com.jugaltaneja.michost")
        let flow = XCUIApplication(bundleIdentifier: "com.jugaltaneja.flowvoice")
        allowFullAccess(XCUIApplication(bundleIdentifier: "com.apple.springboard"))
        useTinyASR(flow)
        let boxes = (ProcessInfo.processInfo.environment["FLOW_BOXES"] ?? "plain view refocus renew web").split(separator: " ").map(String.init)
        for box in boxes {
            // Each box starts with a FlowVoice that is closed, so the first dictation opens it.
            flow.terminate()
            host.terminate()
            sleep(10)
            host.launchArguments = ["-box", box]
            XCTAssertTrue(showKeyboard(host).exists, "\(box): no FlowVoice keyboard")
            let mic = host.buttons.matching(NSPredicate(format: "label == 'Dictate' AND identifier != 'dictation'")).firstMatch
            func words() -> Int { host.staticTexts["typed"].label.lowercased().components(separatedBy: "office").count - 1 }
            // The second dictation stays in the host. Then the person leaves while it is transcribed, and after that
            // the keyboard is put away and called back. The app takes three seconds longer than usual in this check.
            // In the plain box the keyboard gives up before the app has opened, as with a phone that is slow.
            let impatient = ProcessInfo.processInfo.environment["FLOW_GROUP"].map { URL(fileURLWithPath: $0).appendingPathComponent("mic-check.impatient") }
            if box == "plain", let impatient { try? Data().write(to: impatient) }
            defer { if let impatient { try? FileManager.default.removeItem(at: impatient) } }
            for (round, way) in ["opens the app", "stays", "leaves", "hides the keyboard"].enumerated() {
                if round == 1, let impatient { try? FileManager.default.removeItem(at: impatient) }
                let hide = host.buttons["Hide"].firstMatch
                if way == "hides the keyboard", !hide.exists { continue }
                guard mic.waitForExistence(timeout: 10) else { XCTFail("\(box), \(way): no microphone"); picture("d \(box) \(round) no mic"); break }
                let already = words()
                mic.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
                if round == 0 { _ = flow.wait(for: .runningForeground, timeout: 60); sleep(2) }
                let insert = host.buttons["Insert"].firstMatch
                var ready = false
                for turn in 1...50 where !ready {
                    ready = insert.exists && insert.isHittable
                    if !ready { Thread.sleep(forTimeInterval: 0.5); if turn % 10 == 0 { leaveAppleKeyboard(host) } }
                }
                guard ready else { XCTFail("\(box), \(way): not listening"); picture("d \(box) \(round) not listening"); host.activate(); break }
                sleep(2)
                insert.tap()
                if way == "leaves" { XCUIDevice.shared.press(.home); sleep(8); host.activate() }
                if way == "hides the keyboard" { hide.tap() }
                for turn in 1...50 where words() == already { Thread.sleep(forTimeInterval: 0.5); if turn % 10 == 0 { leaveAppleKeyboard(host) } }
                sleep(3)
                picture("d \(box) \(round) \(way)")
                let offered = host.buttons.matching(NSPredicate(format: "label CONTAINS 'Insert again' OR label CONTAINS 'not typed yet'")).firstMatch.exists
                print("MIC dictation: \(box), \(way): typed \(words() - already) times, offered again=\(offered)")
                XCTAssertEqual(words() - already, 1, "\(box), \(way)")
            }
        }
    }

    /// "Scratch that" alone takes out the last dictation, and nothing else.
    func testScratchThat() throws {
        continueAfterFailure = true
        let host = XCUIApplication(bundleIdentifier: "com.jugaltaneja.michost")
        let flow = XCUIApplication(bundleIdentifier: "com.jugaltaneja.flowvoice")
        let group = URL(fileURLWithPath: try XCTUnwrap(ProcessInfo.processInfo.environment["FLOW_GROUP"]))
        allowFullAccess(XCUIApplication(bundleIdentifier: "com.apple.springboard"))
        useTinyASR(flow)
        host.launchArguments = ["-box", "plain"]
        XCTAssertTrue(showKeyboard(host).exists, "No FlowVoice keyboard")
        let mic = host.buttons.matching(NSPredicate(format: "label == 'Dictate' AND identifier != 'dictation'")).firstMatch
        func typed() -> String { host.staticTexts["typed"].exists ? host.staticTexts["typed"].label : "" }
        func notice(_ text: String) -> XCUIElement { host.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch }
        func say(_ name: String) {
            let begun = Date()
            try? FileManager.default.removeItem(at: group.appendingPathComponent("mic-check.pcm"))
            try? FileManager.default.copyItem(at: group.appendingPathComponent(name), to: group.appendingPathComponent("mic-check.pcm"))
            guard mic.waitForExistence(timeout: 15) else { return XCTFail("No microphone") }
            mic.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            let insert = host.buttons["Insert"].firstMatch
            for turn in 1...120 where !(insert.exists && insert.isHittable) { Thread.sleep(forTimeInterval: 0.5); if turn % 10 == 0 { leaveAppleKeyboard(host) } }
            guard insert.exists, insert.isHittable else { picture("x not listening"); return XCTFail("Not listening") }
            sleep(1)
            insert.tap()
            for _ in 1...60 where !(mic.exists && mic.isHittable) { Thread.sleep(forTimeInterval: 0.5) }
            sleep(2)
            print("MIC scratch: \(name) took \(Int(-begun.timeIntervalSinceNow)) s")
        }
        say("sentence.pcm")
        XCTAssertTrue(typed().contains("office"), typed())
        say("scratch.pcm")
        picture("x1 scratched")
        print("MIC scratch: after the first '\(typed())' removed=\(notice("Removed").exists)")
        XCTAssertFalse(typed().lowercased().contains("office"), typed())
        XCTAssertFalse(typed().lowercased().contains("scratch"), typed())
        // Two dictations: only the second goes.
        say("sentence.pcm")
        say("sentence.pcm")
        XCTAssertEqual(typed().components(separatedBy: "office").count, 3, typed())
        say("scratch.pcm")
        print("MIC scratch: one of two '\(typed())'")
        XCTAssertEqual(typed().components(separatedBy: "office").count, 2, typed())
        // Something was typed since, so nothing may go.
        say("sentence.pcm")
        let key = host.descendants(matching: .any).matching(NSPredicate(format: "label ==[c] 'a' AND identifier != 'field' AND identifier != 'typed'")).firstMatch
        XCTAssertTrue(key.waitForExistence(timeout: 5))
        key.tap()
        let before = typed()
        say("scratch.pcm")
        picture("x2 kept")
        print("MIC scratch: kept '\(typed())'")
        XCTAssertEqual(typed(), before)
        let offer = notice("No dictation to remove")
        XCTAssertTrue(offer.exists)
        if offer.exists { offer.tap(); sleep(2) }
        XCTAssertTrue(typed().contains("Scratch that"), typed())
        picture("x3 typed it")
    }

    /// Fields that take only numbers get large keys, and everything else stays as it was.
    func testNumberPad() {
        continueAfterFailure = true
        let host = XCUIApplication(bundleIdentifier: "com.jugaltaneja.michost")
        func key(_ name: String) -> XCUIElement { host.descendants(matching: .any).matching(NSPredicate(format: "label == %@ AND identifier != 'field'", name)).firstMatch }
        func press(_ names: String...) { for name in names { key(name).tap() } }
        func typed() -> String { host.staticTexts["typed"].exists ? host.staticTexts["typed"].label : "" }
        for box in ["amount", "whole"] {
            host.terminate()
            host.launchArguments = ["-box", box]
            guard showKeyboard(host).exists else { XCTFail("\(box): no FlowVoice keyboard"); continue }
            sleep(2)
            picture("n \(box)")
            XCTAssertFalse(key("q").exists, "\(box) shows letters")
            XCTAssertGreaterThan(key("5").frame.width, 90, "\(box) has small keys")
            XCTAssertEqual(key(".").exists, box == "amount")
            press("1", "2", "0")
            if box == "amount" { press(".", "5", "7"); press("delete") }
            XCTAssertEqual(typed(), box == "amount" ? "120.5" : "120")
            XCTAssertTrue(key("letters").exists)
            press("letters"); sleep(1)
            XCTAssertTrue(key("q").exists || key("Q").exists, "No letters")
            picture("n \(box) letters")
            press("numbers"); sleep(1); press("number pad"); sleep(1)
            XCTAssertFalse(key("q").exists)
            press("9")
            XCTAssertEqual(typed(), box == "amount" ? "120.59" : "1209")
            XCUIDevice.shared.orientation = .landscapeLeft
            sleep(3)
            picture("n \(box) side")
            press("3")
            XCTAssertEqual(typed(), box == "amount" ? "120.593" : "12093")
            XCUIDevice.shared.orientation = .portrait
            sleep(3)
            host.textFields["note"].firstMatch.tap()
            sleep(2)
            picture("n \(box) note")
            XCTAssertTrue(key("q").exists || key("Q").exists, "An ordinary field lost its letters")
            XCTAssertTrue(key("space").exists)
            host.textFields["field"].firstMatch.tap()
            sleep(2)
            XCTAssertFalse(key("q").exists, "The number pad did not come back")
            print("MIC digits: \(box) typed \(typed())")
        }
        // iOS shows its own keyboard for telephone numbers.
        host.terminate()
        host.launchArguments = ["-box", "phone"]
        host.launch()
        sleep(5)
        picture("n phone")
        print("MIC digits: phone field shows FlowVoice=\(host.buttons["Keyboard options"].exists)")
    }

    /// Downloads TinyASR in Settings, which also turns it on.
    private func useTinyASR(_ flow: XCUIApplication) {
        func row(_ text: String) -> XCUIElement { flow.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", text)).firstMatch }
        func reach(_ text: String) {
            _ = row(text).waitForExistence(timeout: 5)
            for _ in 0..<6 where !(row(text).exists && row(text).isHittable) { flow.swipeUp(velocity: .slow); sleep(1) }
        }
        flow.launch()
        _ = flow.buttons["Settings"].firstMatch.waitForExistence(timeout: 30)
        flow.buttons["Settings"].firstMatch.tap()
        sleep(2)
        for name in ["Transcription", "Download TinyASR"] {
            reach(name)
            guard row(name).exists else { return XCTFail("No \(name)\n\(flow.debugDescription)") }
            row(name).tap()
            sleep(2)
        }
        XCTAssertTrue(flow.switches["Use TinyASR"].firstMatch.waitForExistence(timeout: 300), "TinyASR did not get ready")
    }

    /// The switch in the app, then a dictation that must not open the app.
    func testMicrophoneSwitch() {
        continueAfterFailure = true
        let host = XCUIApplication(bundleIdentifier: "com.jugaltaneja.michost")
        let flow = XCUIApplication(bundleIdentifier: "com.jugaltaneja.flowvoice")
        allowFullAccess(XCUIApplication(bundleIdentifier: "com.apple.springboard"))
        flow.launch()
        let control = flow.descendants(matching: .any).matching(NSPredicate(format: "label == 'Keyboard microphone'")).firstMatch
        guard control.waitForExistence(timeout: 30) else {
            picture("s0 no switch")
            return XCTFail("No switch\n\(flow.debugDescription)")
        }
        sleep(2)
        picture("s1 off")
        XCTAssertEqual(control.value as? String, "Off")
        control.tap()
        XCTAssertTrue(flow.staticTexts["Microphone is on"].waitForExistence(timeout: 45), "No message")
        picture("s2 turned on")
        XCTAssertEqual(control.value as? String, "On")
        for tab in ["Notetaker", "My Voice", "Scratchpad", "Dictation"] {
            flow.buttons[tab].firstMatch.tap()
            sleep(2)
            XCTAssertEqual(control.value as? String, "On", tab)
            picture("s3 \(tab)")
        }
        control.tap()
        XCTAssertTrue(flow.staticTexts["Microphone is off"].waitForExistence(timeout: 45), "No message")
        picture("s4 turned off")
        XCTAssertEqual(control.value as? String, "Off")
        sleep(2)
        control.tap()
        sleep(3)
        XCTAssertEqual(control.value as? String, "On")
        let menu = showKeyboard(host)
        XCTAssertTrue(menu.exists, "The FlowVoice keyboard is not showing")
        let mic = host.buttons.matching(NSPredicate(format: "label == 'Dictate' AND identifier != 'dictation'")).firstMatch
        guard mic.exists else { return XCTFail("No microphone button") }
        mic.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        sleep(4)
        picture("s5 dictating")
        print("MIC switch: host=\(host.state.rawValue) flow=\(flow.state.rawValue)")
        XCTAssertEqual(host.state, .runningForeground, "The app opened although the microphone was on")
        XCTAssertTrue(host.staticTexts["Listening"].exists, "The keyboard is not listening")
    }

    func testMicrophoneButton() {
        continueAfterFailure = true
        let host = XCUIApplication(bundleIdentifier: "com.jugaltaneja.michost")
        let flow = XCUIApplication(bundleIdentifier: "com.jugaltaneja.flowvoice")
        let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        allowFullAccess(board)
        let menu = showKeyboard(host)
        let field = host.descendants(matching: .any)["field"].firstMatch
        sleep(4)
        picture("1 keyboard")
        print("MIC tree before:\n\(host.debugDescription)")
        XCTAssertTrue(menu.exists, "The FlowVoice keyboard is not showing")
        // Apple's own key has the same name, and the identifier "dictation".
        let mic = host.buttons.matching(NSPredicate(format: "label == 'Dictate' AND identifier != 'dictation'")).firstMatch
        guard menu.exists, mic.exists else { return XCTFail("No microphone button") }
        print("MIC 0: button at \(mic.frame)")
        // The second round is with a FlowVoice that has to start again.
        for round in 1...2 {
            mic.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            XCTAssertTrue(flow.wait(for: .runningForeground, timeout: 20) || host.staticTexts["Listening"].exists, "FlowVoice did not open")
            // Both count as in front while iOS moves from one to the other.
            sleep(2)
            var alone = false
            for _ in 0..<26 where !alone {
                // The states XCTest gives can be old. A key on the screen is not.
                let listening = host.staticTexts["Listening"].firstMatch
                alone = listening.exists && listening.isHittable
                if !alone { Thread.sleep(forTimeInterval: 0.5) }
            }
            print("MIC 0: round \(round) returned by itself=\(alone)")
            if round == 2 { picture("2 round 2") }
            XCTAssertTrue(alone, "FlowVoice did not return by itself in round \(round)")
            if !alone {
                flow.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 48, dy: UIDevice.current.userInterfaceIdiom == .pad ? 10 : 38)).tap()
                if !host.wait(for: .runningForeground, timeout: 8) { print("MIC 0: the link did not work"); host.activate() }
            }
            XCTAssertTrue(host.staticTexts["Listening"].waitForExistence(timeout: 20), "The keyboard is not listening")
            XCTAssertFalse(host.staticTexts["iPhone Microphone"].exists, "The keyboard records by itself although FlowVoice opened")
            picture("3 round \(round) back")
            if round == 1 {
                host.buttons["Close"].firstMatch.tap()
                sleep(2)
                flow.terminate()
                // Until then the keyboard counts on FlowVoice still running.
                sleep(10)
                // iOS ends the keyboard together with its app, and shows Apple's until the globe key is pressed.
                for _ in 1...4 where !menu.exists {
                    let next = host.buttons["Next keyboard"].firstMatch
                    if next.exists { next.tap() }
                    _ = menu.waitForExistence(timeout: 8)
                }
                XCTAssertTrue(mic.waitForExistence(timeout: 10), "No microphone button")
                picture("4 before round 2")
            }
        }
    }

    /// Downloads TinyASR in Settings, then lets the app read recordings a keyboard left for it, and looks at the keyboard's memory.
    /// FLOW_SAMPLES is a folder of .wav files, FLOW_GROUP the app group's folder. run.sh gives both.
    func testTinyASR() throws {
        continueAfterFailure = true
        let given = ProcessInfo.processInfo.environment
        let samples = URL(fileURLWithPath: try XCTUnwrap(given["FLOW_SAMPLES"])), group = URL(fileURLWithPath: try XCTUnwrap(given["FLOW_GROUP"]))
        let flow = XCUIApplication(bundleIdentifier: "com.jugaltaneja.flowvoice")
        // A row's label can go on with its value, as in "Transcription, Apple".
        func row(_ text: String) -> XCUIElement { flow.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", text)).firstMatch }
        @discardableResult func reach(_ text: String) -> Bool {
            _ = row(text).waitForExistence(timeout: 5)
            for _ in 0..<6 where !(row(text).exists && row(text).isHittable) { flow.swipeUp(velocity: .slow); sleep(1) }
            return row(text).exists
        }
        func settings(_ page: String) {
            flow.launchArguments = []
            flow.launch()
            XCTAssertTrue(flow.buttons["Settings"].firstMatch.waitForExistence(timeout: 30))
            flow.buttons["Settings"].firstMatch.tap()
            sleep(2)
            guard reach(page) else { return XCTFail("No \(page)\n\(flow.debugDescription)") }
            row(page).tap()
            sleep(2)
        }
        // A language's row says in its value whether it is on, on its way, or what it costs.
        func language(_ name: String) -> XCUIElement { flow.buttons.matching(NSPredicate(format: "label == %@", name)).firstMatch }
        func find(_ name: String) -> XCUIElement {
            // A swipe can slide past the row, so the list is dragged, first down and then back.
            for turn in 0..<60 where !(language(name).exists && language(name).isHittable) {
                let (from, to) = turn < 30 ? (0.7, 0.3) : (0.3, 0.7)
                flow.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: from))
                    .press(forDuration: 0.05, thenDragTo: flow.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: to)), withVelocity: .default, thenHoldForDuration: 0.1)
            }
            return language(name)
        }
        func languages() { reach("Languages,"); row("Languages,").tap(); sleep(2) }
        func back() { flow.navigationBars.buttons.element(boundBy: 0).tap(); sleep(2) }
        func wait(_ name: String, _ value: String, _ seconds: Int) {
            for _ in 0..<seconds where language(name).value as? String != value { sleep(1) }
            XCTAssertEqual(language(name).value as? String, value, name)
        }
        settings("Transcription")
        picture("t1 before")
        XCTAssertTrue(reach("Languages,"))
        languages()
        picture("t2 choose")
        XCTAssertEqual(language("English").value as? String, "On")
        find("Hindi").tap()
        sleep(1)
        flow.swipeDown(velocity: .fast); flow.swipeDown(velocity: .fast); flow.swipeDown(velocity: .fast)
        sleep(1)
        XCTAssertEqual(language("Hindi").value as? String, "On")
        picture("t2 two chosen")
        back()
        let download = row("Download TinyASR")
        guard reach("Download TinyASR") else { return XCTFail("No download\n\(flow.debugDescription)") }
        XCTAssertTrue(download.label.contains("71"), download.label)
        XCTAssertTrue(row("Download Nemotron").exists || row("This iPhone").exists)
        download.tap()
        sleep(1)
        picture("t2 downloading")
        let use = flow.switches["Use TinyASR"].firstMatch
        XCTAssertTrue(use.waitForExistence(timeout: 300), "TinyASR did not get ready\n\(flow.debugDescription)")
        XCTAssertEqual(use.value as? String, "1", "It is not on")
        picture("t3 ready")
        languages()
        // Gujarati has to be downloaded. Marathi is in the Hindi file.
        let gujarati = find("Gujarati")
        print("MIC tiny: Gujarati costs \(gujarati.value as? String ?? "nothing said")")
        gujarati.tap()
        picture("t3 adding")
        let marathi = find("Marathi")
        XCTAssertEqual(marathi.value as? String, "No extra download")
        marathi.tap()
        sleep(1)
        flow.swipeDown(velocity: .fast); flow.swipeDown(velocity: .fast); flow.swipeDown(velocity: .fast); flow.swipeDown(velocity: .fast)
        wait("Marathi", "On", 5)
        wait("Gujarati", "On", 120)
        picture("t3 four languages")
        for sample in try FileManager.default.contentsOfDirectory(at: samples, includingPropertiesForKeys: nil).filter({ $0.pathExtension == "wav" })
            .sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            flow.terminate()
            let name = "keyboard-dictation-\(UUID().uuidString).wav"
            let snapshot = group.appendingPathComponent("dictation-snapshot.json")
            try? FileManager.default.removeItem(at: snapshot)
            try FileManager.default.copyItem(at: sample, to: group.appendingPathComponent(name))
            flow.launchArguments = ["-ipc.keyboard.pendingAudio", name, "-intent.dictation", "YES"]
            flow.launch()
            var text = ""
            for _ in 0..<60 where text.isEmpty {
                sleep(1)
                text = (try? String(contentsOf: snapshot, encoding: .utf8)).flatMap { $0.contains("completed") || $0.contains("failed") ? $0 : nil } ?? ""
            }
            print("MIC tiny: \(sample.lastPathComponent) \(text)")
            XCTAssertTrue(text.contains("completed"), sample.lastPathComponent)
            sleep(2)
            picture("t4 \(sample.lastPathComponent)")
        }
        flow.terminate()
        settings("Transcription")
        languages()
        // Without the file, its language goes too. The file that holds the others stays.
        let remove = flow.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Remove Gujarati'")).firstMatch
        for _ in 0..<30 where !(remove.exists && remove.isHittable) { flow.swipeUp(velocity: .fast) }
        picture("t5 downloaded")
        if remove.exists { remove.tap(); sleep(1); flow.buttons["Remove"].firstMatch.tap(); sleep(2) } else { XCTFail("No Remove") }
        XCTAssertFalse(remove.exists)
        back()
        XCTAssertFalse(row("Languages,").label.contains("Gujarati"), row("Languages,").label)
        XCTAssertTrue(row("Languages,").label.contains("Marathi"), row("Languages,").label)
        reach("Last keyboard transcription")
        picture("t5 after")
        XCTAssertTrue(flow.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'TinyASR · On device' OR value CONTAINS 'TinyASR · On device'")).firstMatch.exists, "TinyASR was not used")
        let host = XCUIApplication(bundleIdentifier: "com.jugaltaneja.michost")
        allowFullAccess(XCUIApplication(bundleIdentifier: "com.apple.springboard"))
        XCTAssertTrue(showKeyboard(host).exists, "The FlowVoice keyboard is not showing")
        sleep(6)
        picture("t6 keyboard")
        settings("Diagnostics")
        reach("Keyboard memory")
        picture("t7 diagnostics")
        print("MIC tiny: \(flow.staticTexts.allElementsBoundByIndex.map(\.label).filter { $0.contains("MB") })")
    }
}
