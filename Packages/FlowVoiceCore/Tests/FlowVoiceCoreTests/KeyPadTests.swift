import XCTest
@testable import FlowVoiceCore

final class KeyPadTests: XCTestCase {
    private let width: CGFloat = 393
    private func pad(_ field: KeyboardField = .text, globe: Bool = false) -> KeyPad {
        let width = self.width
        return KeyPad(width: width) { KeyboardLayout(page: $0, width: width, sizes: .fitting(width: width, landscape: false), field: field, globe: globe, currency: "₹") }
    }
    private func at(_ pad: KeyPad, _ kind: KeyKind) -> CGPoint {
        let frame = pad.layout.keys.first { $0.kind == kind }!.frame
        return CGPoint(x: frame.midX, y: frame.midY)
    }
    private func tap(_ pad: inout KeyPad, _ kind: KeyKind, _ time: Double = 0) -> [KeyEffect] {
        let point = at(pad, kind)
        return pad.down(1, point, time) + pad.up(1, point, time + 0.05)
    }
    private func text(_ effects: [KeyEffect]) -> String {
        effects.map { if case .insert(let s) = $0 { return s }; return $0 == .space ? " " : "" }.joined()
    }

    func testKeysFillTheRowsWithoutOverlap() {
        for width: CGFloat in [320, 375, 393, 440, 852] {
            for page in [KeyboardPage.letters, .numbers, .symbols] {
                for field in [KeyboardField.text, .email, .url, .search] {
                    for (globe, emoji) in [(true, true), (true, false), (false, true), (false, false)] {
                        let keys = KeyboardLayout(page: page, width: width, sizes: .fitting(width: width, landscape: width > 600), field: field, globe: globe, emoji: emoji).keys
                        for (i, a) in keys.enumerated() {
                            XCTAssertGreaterThan(a.frame.width, 15)
                            XCTAssertTrue(a.frame.minX >= 3.9 && a.frame.maxX <= width - 3.9, "\(a) \(width)")
                            for b in keys[(i + 1)...] { XCTAssertFalse(a.frame.insetBy(dx: 0.1, dy: 0.1).intersects(b.frame), "\(a) \(b)") }
                        }
                    }
                }
            }
        }
    }

    func testTabletKeysAreTallAndFillTheRows() {
        for width: CGFloat in [744, 820, 834, 1024, 1133, 1376] {
            let sizes = KeyboardSizes.fitting(width: width, tablet: true)
            XCTAssertTrue(sizes.tablet)
            XCTAssertGreaterThanOrEqual(sizes.key, 44)
            for page in [KeyboardPage.letters, .numbers, .symbols] {
                for field in [KeyboardField.text, .email, .url, .search] {
                    for (globe, emoji) in [(true, true), (true, false), (false, true), (false, false)] {
                        let layout = KeyboardLayout(page: page, width: width, sizes: sizes, field: field, globe: globe, emoji: emoji)
                        for row in 0..<4 {
                            let keys = layout.keys.filter { abs($0.frame.minY - CGFloat(row) * (sizes.key + sizes.row)) < 1 }.sorted { $0.frame.minX < $1.frame.minX }
                            if row != 1 { XCTAssertEqual(keys.first!.frame.minX, sizes.side, accuracy: 0.01) }
                            XCTAssertEqual(keys.last!.frame.maxX, width - sizes.side, accuracy: 0.01)
                            for key in keys { XCTAssertGreaterThan(key.frame.width, 44) }
                            for (a, b) in zip(keys, keys.dropFirst()) { XCTAssertEqual(b.frame.minX - a.frame.maxX, sizes.gap, accuracy: 0.01) }
                        }
                        XCTAssertGreaterThan(layout.keys.first { $0.kind == .space }!.frame.width, width * 0.2)
                        XCTAssertEqual(layout.keys.filter { $0.kind == .dismiss }.count, 1)
                        // As on Apple's keyboard, delete ends the first row and return the second.
                        XCTAssertEqual(layout.keys[layout.key(at: CGPoint(x: width, y: 5))!].kind, .delete)
                        XCTAssertEqual(layout.keys[layout.key(at: CGPoint(x: width, y: sizes.key + sizes.row + 5))!].kind, .enter)
                        XCTAssertEqual(layout.keys.filter { $0.kind == .enter }.count, 1)
                    }
                }
            }
        }
        // The floating keyboard, and an iPhone on its side.
        XCTAssertEqual(KeyboardSizes.fitting(width: 320, tablet: true), .fitting(width: 320, landscape: false))
        XCTAssertEqual(KeyboardSizes.fitting(width: 852, tablet: false), .fitting(width: 852, landscape: true))
    }

    func testNumberPad() {
        for width: CGFloat in [320, 375, 393, 440, 744, 852, 1024, 1376] {
            for tablet in [false, true] {
                let sizes = KeyboardSizes.fitting(width: width, tablet: tablet)
                for separator in [nil, "."] {
                    for globe in [false, true] {
                        let layout = KeyboardLayout(page: .digits, width: width, sizes: sizes, field: .digits(separator: separator), globe: globe)
                        let keys = layout.keys
                        for (i, a) in keys.enumerated() {
                            XCTAssertGreaterThan(a.frame.width, 27, "\(a) \(width)")
                            XCTAssertTrue(a.frame.minX >= 3.9 && a.frame.maxX <= width - 3.9 && a.frame.minY >= -3 && a.frame.maxY <= sizes.keysHeight + sizes.bottom + 0.1, "\(a) \(width)")
                            XCTAssertEqual(layout.key(at: CGPoint(x: a.frame.midX, y: a.frame.minY + 1)), i)
                            XCTAssertEqual(layout.key(at: CGPoint(x: a.frame.midX, y: a.frame.maxY - 1)), i)
                            for b in keys[(i + 1)...] { XCTAssertFalse(a.frame.insetBy(dx: 0.1, dy: 0.1).intersects(b.frame), "\(a) \(b)") }
                        }
                        func count(_ kind: KeyKind) -> Int { keys.filter { $0.kind == kind }.count }
                        for digit in 0...9 {
                            XCTAssertEqual(count(.character(String(digit))), 1)
                            XCTAssertGreaterThan(keys.first { $0.kind == .character(String(digit)) }!.frame.width, 95)
                        }
                        XCTAssertEqual(count(.character(".")), separator == nil ? 0 : 1)
                        XCTAssertEqual(count(.globe), globe ? 1 : 0)
                        XCTAssertEqual(count(.delete), 1)
                        XCTAssertEqual(count(.page(.letters)), 1)
                        XCTAssertEqual(count(.dismiss), sizes.tablet ? 1 : 0)
                        XCTAssertEqual(count(.space) + count(.enter) + count(.emoji), 0)
                        // On a phone held upright every touch finds a key. Beside the pad on a wide screen it must not.
                        XCTAssertEqual(layout.key(at: CGPoint(x: 1, y: 5)) == nil, width >= 744)
                    }
                }
            }
        }
    }

    func testNumberPadHasApplesSizes() {
        // Measured on Apple's number pad on a phone 393 points wide.
        let layout = KeyboardLayout(page: .digits, width: 393, sizes: .fitting(width: 393, landscape: false), field: .digits(separator: "."))
        let one = layout.keys[0].frame, five = layout.keys[4].frame
        XCTAssertEqual(one.height, 48)
        XCTAssertEqual(one.width, 123.8, accuracy: 0.5)
        XCTAssertEqual(five.minX - one.maxX, 6, accuracy: 0.01)
        XCTAssertEqual(five.minY - one.maxY, 6, accuracy: 0.01)
        XCTAssertEqual((0...9).map { KeyboardLayout.letters(under: String($0)) ?? "" }, ["", "", "ABC", "DEF", "GHI", "JKL", "MNO", "PQRS", "TUV", "WXYZ"])
    }

    func testNumberPadTypesAndLeadsToEveryPage() {
        var pad = pad(.digits(separator: "."))
        pad.swipes = true
        pad.show(.digits)
        XCTAssertEqual(text(tap(&pad, .character("1")) + tap(&pad, .character("2")) + tap(&pad, .character(".")) + tap(&pad, .character("5"))), "12.5")
        XCTAssertEqual(pad.layout.page, .digits)
        // No accents, no enlarged key.
        let zero = at(pad, .character("0"))
        XCTAssertEqual(pad.down(5, zero, 1), [.press])
        XCTAssertNil(pad.preview)
        XCTAssertFalse(pad.pressed.isEmpty)
        XCTAssertEqual(pad.held(5, key: pad.letter(under: 5), 2), [])
        XCTAssertEqual(pad.up(5, zero, 2), [.insert("0")])
        XCTAssertEqual(tap(&pad, .delete), [.press, .delete(held: true), .deleteEnded])
        // To the letters, to the signs, and back to the pad.
        _ = tap(&pad, .page(.letters))
        XCTAssertEqual(pad.layout.page, .letters)
        _ = tap(&pad, .page(.numbers))
        XCTAssertEqual(pad.layout.page, .numbers)
        XCTAssertFalse(pad.layout.keys.contains { $0.kind == .page(.letters) })
        _ = tap(&pad, .page(.digits))
        XCTAssertEqual(pad.layout.page, .digits)
        // Other fields have no such key.
        for field in [KeyboardField.text, .email, .url, .search] {
            for page in [KeyboardPage.letters, .numbers, .symbols] {
                XCTAssertFalse(KeyboardLayout(page: page, width: 393, sizes: .fitting(width: 393, landscape: false), field: field).keys.contains { $0.kind == .page(.digits) })
            }
        }
    }

    func testHideKeyboardKey() {
        var pad = KeyPad(width: 744) { KeyboardLayout(page: $0, width: 744, sizes: .fitting(width: 744, tablet: true)) }
        let point = at(pad, .dismiss)
        XCTAssertEqual(pad.down(1, point, 0), [.press])
        XCTAssertEqual(pad.up(1, point, 0.1), [.dismiss])
        XCTAssertTrue(pad.pressed.isEmpty)
    }

    func testEveryPointHasAKey() {
        let layout = pad().layout
        func kind(_ x: CGFloat, _ y: CGFloat) -> KeyKind { layout.keys[layout.key(at: CGPoint(x: x, y: y))!].kind }
        XCTAssertEqual(kind(1, 75), .character("a"))
        XCTAssertEqual(kind(392, 75), .character("l"))
        XCTAssertEqual(kind(0, -20), .character("q"))
        XCTAssertEqual(kind(200, 400), .space)
        for x in stride(from: CGFloat(0), to: width, by: 3) { for y in stride(from: CGFloat(-10), to: 230, by: 3) { XCTAssertNotNil(layout.key(at: CGPoint(x: x, y: y))) } }
    }

    func testFastTypingKeepsItsOrder() {
        var pad = pad()
        var out: [KeyEffect] = []
        out += pad.down(1, at(pad, .character("t")), 0)
        XCTAssertEqual(text(out), "")
        out += pad.down(2, at(pad, .character("h")), 0.03)
        XCTAssertEqual(text(out), "t")
        out += pad.down(3, at(pad, .space), 0.06)
        out += pad.up(2, at(pad, .character("h")), 0.07)
        out += pad.down(4, at(pad, .character("e")), 0.08)
        out += pad.up(1, at(pad, .character("t")), 0.09)
        out += pad.up(3, at(pad, .space), 0.1)
        out += pad.up(4, at(pad, .character("e")), 0.12)
        XCTAssertEqual(text(out), "th e")
        XCTAssertTrue(pad.pressed.isEmpty)
    }

    func testSlidingToTheNextKeyTypesThatOne() {
        var pad = pad()
        _ = pad.down(1, at(pad, .character("g")), 0)
        _ = pad.move(1, at(pad, .character("h")), 0.1)
        XCTAssertEqual(pad.preview.flatMap(pad.title), "h")
        XCTAssertEqual(text(pad.up(1, at(pad, .character("h")), 0.2)), "h")
    }

    func testShift() {
        var pad = pad()
        pad.suggestCapital(true)
        XCTAssertEqual(text(tap(&pad, .character("a"))), "A")
        XCTAssertEqual(text(tap(&pad, .character("a"))), "a")
        _ = tap(&pad, .shift, 1)
        pad.suggestCapital(false)
        XCTAssertEqual(text(tap(&pad, .character("b"), 2)), "B")
        _ = tap(&pad, .shift, 3); _ = tap(&pad, .shift, 3.2)
        XCTAssertEqual(pad.shift, .locked)
        XCTAssertEqual(text(tap(&pad, .character("c"), 4) + tap(&pad, .character("d"), 5)), "CD")
        _ = tap(&pad, .shift, 6)
        XCTAssertEqual(pad.shift, .off)
        // Held like on a computer.
        _ = pad.down(9, at(pad, .shift), 7)
        XCTAssertEqual(text(tap(&pad, .character("e"), 7.1) + tap(&pad, .character("f"), 7.3)), "EF")
        _ = pad.up(9, at(pad, .shift), 7.5)
        XCTAssertEqual(pad.shift, .off)
    }

    func testPagesReturnToLetters() {
        var pad = pad()
        _ = tap(&pad, .page(.numbers))
        XCTAssertEqual(pad.layout.page, .numbers)
        _ = tap(&pad, .space)
        XCTAssertEqual(pad.layout.page, .numbers)
        XCTAssertEqual(text(tap(&pad, .character("₹"))), "₹")
        _ = tap(&pad, .space)
        XCTAssertEqual(pad.layout.page, .letters)
        _ = tap(&pad, .page(.numbers))
        _ = tap(&pad, .character("'"))
        XCTAssertEqual(pad.layout.page, .letters)
        // Press 123, slide to a symbol, let go.
        _ = pad.down(1, at(pad, .page(.numbers)), 0)
        let five = at(pad, .character("5"))
        _ = pad.move(1, five, 0.2)
        XCTAssertEqual(text(pad.up(1, five, 0.3)), "5")
        XCTAssertEqual(pad.layout.page, .letters)
    }

    func testHoldingAKeyOffersAlternates() {
        for (key, second) in [("e", "è"), ("o", "ò")] {
            var pad = pad()
            let point = at(pad, .character(key))
            XCTAssertTrue(pad.down(1, point, 0).contains(.hold(touch: 1, after: KeyPad.alternatesDelay)))
            XCTAssertEqual(pad.held(1, key: pad.letter(under: 1), 0.45), [.tick])
            let row = pad.choices!
            XCTAssertEqual(row.options[row.selected], key)
            XCTAssertTrue(row.frame.minX >= 0 && row.frame.maxX <= width)
            let target = row.frame.minX + 4 + (CGFloat(row.options.firstIndex(of: second)!) + 0.5) * row.cell
            _ = pad.move(1, CGPoint(x: target, y: point.y), 0.6)
            XCTAssertEqual(text(pad.up(1, CGPoint(x: target, y: point.y), 0.7)), second)
            XCTAssertNil(pad.choices)
        }
        // A late timer for a key the finger has left does nothing.
        var pad = pad()
        _ = pad.down(1, at(pad, .character("e")), 0)
        let old = pad.letter(under: 1)
        _ = pad.move(1, at(pad, .character("u")), 0.2)
        XCTAssertEqual(pad.held(1, key: old, 0.45), [])
    }

    func testHoldingSpaceMovesTheCursor() {
        var pad = pad()
        let point = at(pad, .space)
        _ = pad.down(1, point, 0)
        XCTAssertEqual(pad.held(1, key: nil, 0.36), [.tick, .trackpad(true)])
        XCTAssertEqual(pad.move(1, CGPoint(x: point.x + 20, y: point.y), 1), [.move(steps: 2, lines: 0)])
        XCTAssertEqual(pad.up(1, point, 1.2), [.trackpad(false)])
        XCTAssertFalse(pad.isTrackpad)
        XCTAssertEqual(text(tap(&pad, .space, 3)), " ")
    }

    func testDeleteAndFields() {
        var pad = pad(.email, globe: true)
        let point = at(pad, .delete)
        XCTAssertEqual(pad.down(1, point, 0), [.press, .delete(held: true)])
        XCTAssertEqual(pad.up(1, point, 1), [.deleteEnded])
        XCTAssertEqual(text(tap(&pad, .character("@"))), "@")
        XCTAssertTrue(pad.layout.keys.contains { $0.kind == .globe })
        _ = pad.down(1, point, 0)
        XCTAssertEqual(pad.cancel(1), [.deleteEnded])
    }

    func testAutocorrectFixesSlipsAndLeavesHinglishAlone() {
        func fix(_ word: String, _ guesses: [String], _ mine: Set<String> = []) -> String? { Autocorrect.correction(for: word, guesses: guesses, mine: mine) }
        XCTAssertEqual(fix("tomorow", ["tomorrow"]), "tomorrow")
        XCTAssertEqual(fix("meetign", ["meeting"]), "meeting")
        XCTAssertEqual(fix("i", []), "I")
        XCTAssertEqual(fix("Dont", []), "Don't")
        for word in ["nahi", "kaise", "accha", "theek", "karna", "mujhe", "kal", "hello", "Sharma", "GST", "iPhone"] {
            XCTAssertNil(fix(word, ["nah", "raise", "karma", "help", "Sharia"]), word)
        }
        XCTAssertNil(fix("tomorow", ["tomorrow"], ["tomorow"]))
        XCTAssertNil(fix("tomorow", ["tomato"]))
    }
}

final class RecordingFileTests: XCTestCase {
    func testARecordingOutlivesItsProcess() throws {
        let folder = FileManager.default.temporaryDirectory
        let url = folder.appendingPathComponent(RecordingFile.newName())
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertTrue(RecordingFile.isRecordingName(url.lastPathComponent))
        XCTAssertFalse(RecordingFile.isRecordingName("../keyboard-dictation-1.wav"))
        let loud = Data((0..<16_000).flatMap { _ in [UInt8(0), UInt8(8)] })
        var file: RecordingFile? = try RecordingFile(url: url)
        file!.append(loud)
        file = nil // Ended without closing.
        XCTAssertEqual(RecordingFile.repair(url), 1, accuracy: 0.001)
        let second = try RecordingFile(url: url)
        second.append(loud)
        XCTAssertEqual(second.seconds, 2, accuracy: 0.001)
        second.close()
        XCTAssertFalse(second.append(loud))
        let data = try Data(contentsOf: url)
        XCTAssertEqual(data.count, 44 + 64_000)
        XCTAssertEqual(data[40..<44].enumerated().reduce(0) { $0 + Int($1.element) << (8 * $1.offset) }, 64_000)
        XCTAssertEqual(data[4..<8].enumerated().reduce(0) { $0 + Int($1.element) << (8 * $1.offset) }, 64_036)
        XCTAssertFalse(RecordingFile.isSilent(url))
        // Half a sample left by a crash.
        let handle = try FileHandle(forUpdating: url)
        try handle.seekToEnd(); try handle.write(contentsOf: Data([1])); try handle.close()
        XCTAssertEqual(RecordingFile.repair(url), 2, accuracy: 0.001)
        XCTAssertEqual(try Data(contentsOf: url).count, 44 + 64_000)
        XCTAssertEqual(RecordingFile.repair(folder.appendingPathComponent("missing.wav")), 0)
    }

    func testHeartbeatDoesNotUndoTheKeyboard() throws {
        let name = "test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let store = AppGroupStore(defaults: defaults)
        store.saveSnapshot(DictationSessionSnapshot(phase: .recording))
        XCTAssertTrue(DictationFlow.isAbandoned(store.loadSnapshot()))
        store.saveHeartbeat(active: true)
        XCTAssertEqual(store.loadSnapshot().phase, .recording)
        XCTAssertTrue(store.loadSnapshot().isContainerReady)
        XCTAssertFalse(DictationFlow.isAbandoned(store.loadSnapshot()))
        store.saveHeartbeat(active: true, now: Date().addingTimeInterval(-30))
        XCTAssertTrue(DictationFlow.isAbandoned(store.loadSnapshot()))
        store.saveOpenRecording(OpenRecording(fileName: "../x.wav", sessionID: UUID()))
        XCTAssertNil(store.loadOpenRecording())
        let open = OpenRecording(fileName: RecordingFile.newName(), sessionID: UUID())
        store.saveOpenRecording(open)
        XCTAssertEqual(store.loadOpenRecording(), open)
        store.saveOpenRecording(nil)
        XCTAssertNil(store.loadOpenRecording())
    }
}

final class MeetingLinkTests: XCTestCase {
    func testFindsTheJoinAddress() {
        XCTAssertEqual(MeetingLink.find(in: ["Room 4", "Join: https://us02web.zoom.us/j/123?pwd=a\nThanks"])?.absoluteString, "https://us02web.zoom.us/j/123?pwd=a")
        XCTAssertEqual(MeetingLink.find(in: ["<a href=\"https://meet.google.com/abc-defg-hij\">"])?.host, "meet.google.com")
        XCTAssertNil(MeetingLink.find(in: ["https://zoom.us.example.com/j/1", "http://zoom.us/j/1", "https://example.com/meet.google.com", "https://zoom.us/"]))
    }
}
