import UIKit
import FlowVoiceCore

/// Text around a cursor, standing in for the app that is being typed into.
final class Document: NSObject, UITextDocumentProxy {
    var before = "", after = ""
    var documentContextBeforeInput: String? { before }
    var documentContextAfterInput: String? { after }
    var selectedText: String? { nil }
    var documentInputMode: UITextInputMode? { nil }
    var documentIdentifier = UUID()
    var hasText: Bool { !before.isEmpty }
    var keyboardType = UIKeyboardType.default
    var returnKeyType = UIReturnKeyType.default
    var autocapitalizationType = UITextAutocapitalizationType.sentences
    var autocorrectionType = UITextAutocorrectionType.default
    func insertText(_ text: String) { before += text }
    func deleteBackward() { if !before.isEmpty { before.removeLast() } }
    func setMarkedText(_ markedText: String, selectedRange: NSRange) {}
    func unmarkText() {}
    func adjustTextPosition(byCharacterOffset offset: Int) {
        let text = Array(before + after), at = max(0, min(text.count, before.count + offset))
        before = String(text[..<at]); after = String(text[at...])
    }
}

final class Press: UITouch {
    var point = CGPoint.zero
    var time: TimeInterval = 0
    override func location(in view: UIView?) -> CGPoint { point }
    override var timestamp: TimeInterval { time }
}

@main
final class App: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    let document = Document()
    let keys = KeyboardIdleView()
    var held: Press?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        let scene = UserDefaults.standard.string(forKey: "scene") ?? "keys"
        let controller = UIViewController()
        controller.view.backgroundColor = .systemBackground
        let field = UITextField(frame: CGRect(x: 20, y: 120, width: 340, height: 44))
        field.borderStyle = .roundedRect
        controller.view.addSubview(field)
        window = UIWindow(frame: UIScreen.main.bounds)
        window?.rootViewController = controller
        window?.makeKeyAndVisible()
        if scene.hasPrefix("apple") {
            if scene == "apple-search" { field.returnKeyType = .search }
            if scene == "apple-amount" { field.keyboardType = .decimalPad }
        } else {
            let host = UIInputView(frame: CGRect(x: 0, y: 0, width: 393, height: KeyboardSizes.fitting(width: UIScreen.main.bounds.width, tablet: KeyboardDevice.isTablet).total), inputViewStyle: .keyboard)
            let theme = KeyboardTheme.resolve(appearance: .default, trait: UIScreen.main.traitCollection)
            let content: UIView
            if scene.hasPrefix("listening") {
                let view = KeyboardListeningView()
                view.apply(theme: theme)
                var snapshot = DictationSessionSnapshot(phase: .recording)
                snapshot.audioLevel = 0.6
                view.apply(snapshot: snapshot, paused: scene == "listening-paused")
                content = view
            } else {
                keys.document = { [document] in document }
                if scene == "search" { document.returnKeyType = .search; document.keyboardType = .webSearch }
                if scene == "email" { document.keyboardType = .emailAddress }
                if scene.hasPrefix("amount") { document.keyboardType = .decimalPad }
                if scene == "whole" { document.keyboardType = .numberPad }
                keys.apply(theme: theme)
                keys.apply(traits: KeyboardFieldTraits(document), globe: KeyboardDevice.isTablet)
                content = keys
            }
            content.frame = host.bounds
            content.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            host.addSubview(content)
            host.allowsSelfSizing = true
            host.translatesAutoresizingMaskIntoConstraints = false
            let tall = host.heightAnchor.constraint(equalToConstant: host.frame.height)
            tall.isActive = true
            field.inputView = host
            // As in the keyboard extension.
            keys.onMenuChanged = { [keys] in
                tall.constant = KeyboardSizes.fitting(width: UIScreen.main.bounds.width, tablet: KeyboardDevice.isTablet).total + keys.extraHeight
            }
        }
        if scene == "wide" || scene == "amount-wide" {
            // A device on its side, shrunk to fit this screen.
            let tablet = KeyboardDevice.isTablet
            let width: CGFloat = tablet ? 1133 : 852, shrink = UIScreen.main.bounds.width / width
            let height = KeyboardSizes.fitting(width: width, tablet: tablet).total
            keys.removeFromSuperview()
            keys.autoresizingMask = []
            keys.bounds = CGRect(x: 0, y: 0, width: width, height: height)
            keys.center = CGPoint(x: UIScreen.main.bounds.midX, y: 400)
            keys.transform = CGAffineTransform(scaleX: shrink, y: shrink)
            controller.view.backgroundColor = .secondarySystemBackground
            controller.view.addSubview(keys)
            return true
        }
        field.becomeFirstResponder()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.play(scene) }
        return true
    }

    private func cap(_ label: String) -> UIView {
        keys.pad.subviews.first { $0.accessibilityLabel == label && $0.isAccessibilityElement && !($0 is UIButton) }!
    }
    private func type(_ text: String) {
        for character in text {
            let name = character == " " ? "space" : character == "<" ? "delete" : String(character)
            let found = keys.pad.subviews.first { ($0.accessibilityLabel ?? "").lowercased() == name && $0.isAccessibilityElement && !($0 is UIButton) }!
            _ = found.accessibilityActivate()
        }
    }
    private func hold(_ label: String) {
        let touch = Press(), view = cap(label)
        touch.point = CGPoint(x: view.frame.midX, y: view.frame.midY)
        touch.time = ProcessInfo.processInfo.systemUptime
        held = touch
        keys.pad.touchesBegan([touch], with: nil)
    }

    /// Slides a finger over the letters of a word. Without an end, the finger stays down.
    private func swipe(_ word: String, end: Bool = true) {
        let stops = word.map { letter -> CGPoint in
            let view = keys.pad.subviews.first { ($0.accessibilityLabel ?? "").lowercased() == String(letter) && $0.isAccessibilityElement && !($0 is UIButton) }!
            return CGPoint(x: view.frame.midX + 2, y: view.frame.midY + 3)
        }
        let touch = Press()
        touch.time = ProcessInfo.processInfo.systemUptime
        touch.point = stops[0]
        held = touch
        keys.pad.touchesBegan([touch], with: nil)
        for (a, b) in zip(stops, stops.dropFirst()) {
            for i in 1...8 {
                touch.point = CGPoint(x: a.x + (b.x - a.x) * CGFloat(i) / 8, y: a.y + (b.y - a.y) * CGFloat(i) / 8)
                touch.time += 0.016
                keys.pad.touchesMoved([touch], with: nil)
            }
        }
        if end { keys.pad.touchesEnded([touch], with: nil); held = nil }
    }
    private func pull(_ label: String) {
        let touch = Press(), view = cap(label)
        touch.point = CGPoint(x: view.frame.midX, y: view.frame.midY)
        held = touch
        keys.pad.touchesBegan([touch], with: nil)
        for _ in 0..<6 { touch.point.y += 5; touch.time += 0.016; keys.pad.touchesMoved([touch], with: nil) }
    }

    private func play(_ scene: String) {
        switch scene {
        case "swipe": keys.start(); swipe("meeting"); swipe("tomorrow", end: false)
        case "swiped": keys.start(); swipe("meeting"); swipe("theek")
        case "pull": keys.start(); pull("T")
        case "typing": type("meet tomorow")
        case "press": type("hi "); hold("t")
        case "press-top": type("hi "); hold("p")
        case "accents": type("hi "); hold("e")
        case "numbers": _ = cap("numbers").accessibilityActivate()
        case "emoji": _ = cap("emoji").accessibilityActivate()
        case "emoji-flags":
            _ = cap("emoji").accessibilityActivate()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [keys] in
                (keys.emojiPanel?.subviews.first { $0.accessibilityLabel == "Flags" } as? UIButton)?.sendActions(for: .touchUpInside)
            }
        case "emoji-search":
            _ = cap("emoji").accessibilityActivate()
            keys.emojiPanel?.onSearch?(true)
            type("heart")
        case "undo": document.before = "See you tomorrow."; keys.start(); keys.offerUndo("Text added", of: document.before, replaced: nil)
        case "test": test()
        default: break
        }
    }

    private func test() {
        var failures: [String] = []
        func expect(_ keysTyped: String, _ wanted: String) {
            document.before = ""; document.after = ""
            keys.start()
            type(keysTyped)
            if document.before != wanted { failures.append("\(keysTyped) gave \(document.before), not \(wanted)") }
        }
        expect("hello there  ok", "Hello there. Ok")
        expect("teh cat", "The cat")
        expect("see you tomorow ", "See you tomorrow ")
        expect("nahi yaar kaise ho ", "Nahi yaar kaise ho ")
        expect("see you tomorow <", "See you tomorow")
        expect("abc<<", "A")
        func check(_ wanted: String, _ what: String) {
            if document.before != wanted { failures.append("\(what) gave \(document.before), not \(wanted)") }
        }
        document.before = ""
        keys.start()
        swipe("please"); swipe("send"); swipe("the"); swipe("invoice")
        check("Please send the invoice", "swiping")
        type("<")
        check("Please send the ", "delete after a swipe")
        swipe("meeting"); type("ok ")
        check("Please send the meeting ok ", "a letter after a swipe")
        swipe("theek"); _ = cap("numbers").accessibilityActivate(); type("?")
        check("Please send the meeting ok theek?", "a sign after a swipe")
        document.before = ""
        keys.start()
        let first = CACurrentMediaTime()
        for _ in 0..<10 { swipe("international") }
        let each10 = (CACurrentMediaTime() - first) * 100
        if KeyboardDevice.isTablet {
            document.before = ""
            keys.start()
            pull("T"); keys.pad.touchesEnded([held!], with: nil); held = nil
            check("5", "pulling T down")
        }
        document.before = ""
        document.keyboardType = .decimalPad
        keys.apply(traits: KeyboardFieldTraits(document), globe: false)
        keys.start()
        type("1250.75<")
        check("1250.7", "the number pad")
        _ = cap("letters").accessibilityActivate()
        type("a")
        check("1250.7a", "letters from the number pad")
        document.keyboardType = .default
        keys.apply(traits: KeyboardFieldTraits(document), globe: false)
        type("b")
        check("1250.7ab", "a text field after the number pad")
        document.before = ""
        keys.start()
        let start = CACurrentMediaTime()
        for _ in 0..<10 { type("the quick brown fox ") }
        let each = (CACurrentMediaTime() - start) * 1000 / 200
        let report = (failures.isEmpty ? "PASS" : "FAIL\n" + failures.joined(separator: "\n")) + String(format: "\n%.2f ms per key\n%.2f ms per swiped word\n", each, each10)
        testUndo { undone in self.testEmoji { failure, seconds in
            let failure = undone ?? failure
            self.write((failure.map { "FAIL: \($0)\n" + report } ?? report) + String(format: "%.2f s until the emoji show\n", seconds ?? -1))
        } }
    }

    private var notice: UIButton? {
        keys.subviews.compactMap { $0 as? UIButton }.first { !$0.isHidden && ($0.currentTitle?.hasSuffix("Undo") == true || $0.currentTitle?.hasSuffix("Put back") == true) }
    }

    /// Takes a dictation out, puts it back, and checks that typing ends the offer.
    private func testUndo(_ finish: @escaping (String?) -> Void) {
        let said = " कल मिलते हैं.\n- first\n- second 👍🏽"
        document.before = "Hello," + said
        keys.start()
        keys.offerUndo("Text added", of: said, replaced: nil)
        guard let button = notice else { return finish("no undo button") }
        button.sendActions(for: .touchUpInside)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [self] in
            guard document.before == "Hello," else { return finish("undo gave \(document.before)") }
            guard let back = notice, back.currentTitle?.hasSuffix("Put back") == true else { return finish("no put back button") }
            back.sendActions(for: .touchUpInside)
            guard document.before == "Hello," + said else { return finish("put back gave \(document.before)") }
            guard notice != nil else { return finish("no undo after put back") }
            type("a")
            guard notice == nil else { return finish("undo is still offered after typing") }
            document.before = "Dear all"
            keys.offerUndo("Edited", of: "all", replaced: "team")
            notice?.sendActions(for: .touchUpInside)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [self] in
                finish(document.before == "Dear team" ? nil : "undoing an edit gave \(document.before)")
            }
        }
    }

    /// Picks an emoji from the panel and one from its search, then returns to the letters.
    private func testEmoji(_ finish: @escaping (String?, Double?) -> Void) {
        document.before = ""
        _ = cap("emoji").accessibilityActivate()
        guard let panel = keys.emojiPanel else { return finish("no panel", nil) }
        func done(_ failure: String?) { finish(failure, panel.loadTime) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [self] in
            panel.pressFirst { found in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    guard found, self.document.before == "😀" else { return done("the panel gave \(self.document.before)") }
                    panel.onSearch?(true)
                    self.type("rocket")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                        panel.pressFirst { _ in
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                                guard self.document.before == "😀🚀" else { return done("the search gave \(self.document.before)") }
                                panel.onSearch?(false)
                                panel.onLetters?()
                                self.type("a")
                                done(self.document.before.lowercased() == "😀🚀a" && self.keys.emojiPanel == nil ? nil : "the letters gave \(self.document.before)")
                            }
                        }
                    }
                }
            }
        }
    }

    private func write(_ report: String) {
        try? report.write(to: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("result.txt"), atomically: true, encoding: .utf8)
    }
}
