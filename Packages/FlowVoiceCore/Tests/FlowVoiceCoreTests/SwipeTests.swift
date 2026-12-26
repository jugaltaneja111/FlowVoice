import XCTest
@testable import FlowVoiceCore

final class SwipeTests: XCTestCase {
    private func layout(_ width: CGFloat = 393, tablet: Bool = false) -> KeyboardLayout {
        KeyboardLayout(page: .letters, width: width, sizes: .fitting(width: width, tablet: tablet), globe: tablet)
    }
    private func pad(_ width: CGFloat = 393, tablet: Bool = false) -> KeyPad {
        var pad = KeyPad(width: width) { KeyboardLayout(page: $0, width: width, sizes: .fitting(width: width, tablet: tablet), globe: tablet) }
        pad.swipes = true
        if tablet { pad.pulls = "₹" }
        return pad
    }
    private func centre(_ layout: KeyboardLayout, _ letter: Character) -> CGPoint {
        let frame = layout.keys.first { $0.kind == .character(String(letter)) }!.frame
        return CGPoint(x: frame.midX, y: frame.midY)
    }
    /// A finger that cuts corners a little and lands a little low, as real ones do.
    private func path(_ word: String, _ layout: KeyboardLayout) -> [CGPoint] {
        let stops = word.filter(\.isLetter).map { centre(layout, $0) }
        var line: [CGPoint] = []
        for (a, b) in zip(stops, stops.dropFirst()) { for i in 0..<8 { let t = CGFloat(i) / 8; line.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)) } }
        line.append(stops.last!)
        return line.indices.map { i in
            let near = line[max(0, i - 2)...min(line.count - 1, i + 2)]
            return CGPoint(x: near.map(\.x).reduce(0, +) / CGFloat(near.count) + 3, y: near.map(\.y).reduce(0, +) / CGFloat(near.count) + 4)
        }
    }
    private func slide(_ pad: inout KeyPad, _ points: [CGPoint], step: Double = 0.016) -> [KeyEffect] {
        var out = pad.down(1, points[0], 0)
        for (i, point) in points.enumerated().dropFirst() { out += pad.move(1, point, Double(i) * step) }
        return out + pad.up(1, points.last!, Double(points.count) * step)
    }
    private func swipes(_ effects: [KeyEffect]) -> [(ShiftState, String?)] {
        effects.compactMap { if case .swipe(_, let shift, let letter) = $0 { return (shift, letter) } else { return nil } }
    }
    private func typed(_ effects: [KeyEffect]) -> [String] { effects.compactMap { if case .insert(let text) = $0 { return text } else { return nil } } }

    // MARK: Finding words
    /// 120 swipes from people, in the units of the FUTO Swipe data set (MIT licence): tenths of the width and thirds of the height.
    func testRealSwipes() throws {
        struct Swipe: Decodable { var word: String; var points: [[Double]] }
        let url = try XCTUnwrap(Bundle.module.url(forResource: "swipes", withExtension: "json"))
        let all = try JSONDecoder().decode([Swipe].self, from: Data(contentsOf: url))
        let layout = layout(), keys = SwipeKeys(layout)!
        let q = centre(layout, "q"), p = centre(layout, "p"), z = centre(layout, "z")
        var first = 0, three = 0
        for swipe in all {
            let points = swipe.points.map { CGPoint(x: q.x + ($0[0] - 0.5) / 9 * (p.x - q.x), y: q.y + ($0[1] - 0.5) / 2 * (z.y - q.y)) }
            let words = SwipeDecoder.shared.words(for: points, on: keys).map { $0.lowercased() }
            if words.first == swipe.word { first += 1 }
            if words.prefix(3).contains(swipe.word) { three += 1 }
        }
        print("Real swipes: \(first) first, \(three) in three, of \(all.count)")
        XCTAssertGreaterThanOrEqual(Double(first) / Double(all.count), 0.78)
        XCTAssertGreaterThanOrEqual(Double(three) / Double(all.count), 0.87)
    }

    func testDamagedWordListIsSkipped() {
        let list = "\n\t500\nhello\t600\r\nno number\nCafé\t900\n'\t5\nhello2\t900\nhelp\t99999999999999999999999\nworld\t500\nhalf"
        let decoder = SwipeDecoder(Data(list.utf8)), layout = layout(), keys = SwipeKeys(layout)!
        XCTAssertEqual(decoder.words(for: path("world", layout), on: keys), ["world"])
        XCTAssertTrue(decoder.words(for: path("hello", layout), on: keys).contains("hello"))
        XCTAssertEqual(SwipeDecoder(Data()).words(for: path("hello", layout), on: keys), [])
    }

    func testEnglishAndHindiWords() {
        for layout in [layout(), layout(440), layout(320), layout(820, tablet: true)] {
            let keys = SwipeKeys(layout)!
            for word in ["hello", "the", "invoice", "meeting", "please", "balance", "nahi", "kya", "theek", "mujhe", "lekin", "bhai", "don't", "i'm"] {
                let words = SwipeDecoder.shared.words(for: path(word, layout), on: keys)
                XCTAssertTrue(words.prefix(3).contains { $0.lowercased() == word }, "\(word): \(words)")
            }
        }
    }

    func testOwnWordsKeepTheirSpelling() {
        let layout = layout(), keys = SwipeKeys(layout)!
        XCTAssertEqual(SwipeDecoder.shared.words(for: path("nemotron", layout), on: keys, mine: ["Nemotron", "two words", "ok", "₹", "'"]).first, "Nemotron")
        XCTAssertTrue(SwipeDecoder.shared.words(for: [CGPoint(x: 20, y: 20)], on: keys).isEmpty)
        XCTAssertTrue(SwipeDecoder.shared.words(for: [CGPoint(x: 20, y: 20), CGPoint(x: 20, y: 20)], on: keys).isEmpty)
        XCTAssertNil(SwipeKeys(KeyboardLayout(page: .numbers, width: 393, sizes: .fitting(width: 393, tablet: false))))
    }

    // MARK: Touches
    func testSlidingOverLettersIsAWord() {
        var pad = pad()
        pad.suggestCapital(true)
        let points = path("hello", pad.layout)
        _ = pad.down(1, points[0], 0)
        for (i, point) in points.enumerated().dropFirst() { _ = pad.move(1, point, Double(i) * 0.016) }
        XCTAssertNotNil(pad.trail)
        XCTAssertNil(pad.preview)
        XCTAssertTrue(pad.pressed.isEmpty)
        // Resting on a letter during a word does not open its accents.
        XCTAssertTrue(pad.held(1, key: pad.letter(under: 1), 1).isEmpty)
        let end = pad.up(1, points.last!, 1)
        XCTAssertEqual(swipes(end).map(\.0), [.on])
        XCTAssertTrue(typed(end).isEmpty)
        XCTAssertEqual(pad.shift, .off)
        XCTAssertNil(pad.trail)
    }

    func testTheNextTouchEndsTheWord() {
        var pad = pad()
        let points = path("hello", pad.layout)
        _ = pad.down(1, points[0], 0)
        for point in points { _ = pad.move(1, point, 0.1) }
        XCTAssertEqual(swipes(pad.down(2, centre(pad.layout, "a"), 0.5)).count, 1)
        XCTAssertTrue(pad.up(1, points.last!, 0.6).isEmpty)
        XCTAssertEqual(typed(pad.up(2, centre(pad.layout, "a"), 0.7)), ["a"])
    }

    func testShortSlides() {
        var pad = pad()
        let w = centre(pad.layout, "w"), e = centre(pad.layout, "e")
        XCTAssertEqual(swipes(slide(&pad, [w, CGPoint(x: (w.x + e.x) / 2, y: w.y), e])).map(\.1), ["e"])
        // Slow, or not from middle to middle: a finger that slipped.
        XCTAssertEqual(typed(slide(&pad, [w, CGPoint(x: (w.x + e.x) / 2, y: w.y), e], step: 0.2)), ["e"])
        XCTAssertEqual(typed(slide(&pad, [CGPoint(x: w.x + 15, y: w.y), CGPoint(x: e.x - 14, y: w.y)])), ["e"])
        XCTAssertEqual(typed(slide(&pad, [w, w])), ["w"])
        pad.swipes = false
        XCTAssertEqual(typed(slide(&pad, path("hello", pad.layout))), ["o"])
    }

    /// A slow finger that has only reached the next letter: accents used to open here and end the word.
    func testSlowSlideToANeighbourStaysAWord() {
        for tablet in [false, true] {
            for word in ["type", "try", "were", "report", "you", "assist", "opinion"] {
                var pad = tablet ? pad(820, tablet: true) : pad()
                let points = path(word, pad.layout)
                var out = pad.down(1, points[0], 0)
                XCTAssertEqual(out.contains(.hold(touch: 1, after: KeyPad.alternatesDelay)), !KeyboardLayout.alternates(String(word.first!)).isEmpty)
                for (i, point) in points.enumerated().dropFirst() {
                    let moved = pad.move(1, point, Double(i) * 0.12)
                    XCTAssertFalse(moved.contains { if case .hold = $0 { return true } else { return false } }, word)
                    // Every accent timer that could still be running.
                    if i >= 4 { XCTAssertTrue(pad.held(1, key: pad.letter(under: 1), Double(i) * 0.12).isEmpty, word) }
                    out += moved
                }
                XCTAssertNil(pad.choices)
                out += pad.up(1, points.last!, 5)
                XCTAssertEqual(swipes(out).count, 1, word)
                XCTAssertTrue(typed(out).isEmpty, word)
            }
        }
        var pad = pad()
        let t = centre(pad.layout, "t"), y = centre(pad.layout, "y")
        _ = pad.down(1, t, 0)
        XCTAssertNil(pad.trail)
        // A resting finger trembles a little and still gets its accents.
        _ = pad.move(1, CGPoint(x: t.x + 3, y: t.y), 0.2)
        XCTAssertEqual(pad.held(1, key: pad.letter(under: 1), 0.45), [.tick])
        _ = pad.up(1, t, 0.5)
        _ = pad.down(2, t, 1)
        _ = pad.move(2, y, 1.2)
        XCTAssertEqual(pad.trail?.count, 2)
    }

    /// Words with letters side by side, swiped from middle to middle.
    func testNeighbouringLetters() {
        let layout = layout(), keys = SwipeKeys(layout)!
        for word in ["type", "types", "typing", "try", "trying", "were", "we", "tree", "report", "power", "out", "you", "your", "property", "opportunity", "were"] {
            let stops = word.map { centre(layout, $0) }
            var line = [stops[0]]
            for (a, b) in zip(stops, stops.dropFirst()) where a != b { for i in 1...8 { let t = CGFloat(i) / 8; line.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)) } }
            let words = SwipeDecoder.shared.words(for: line, on: keys)
            XCTAssertTrue(words.prefix(2).contains(word), "\(word): \(words)")
        }
    }

    func testCancelledWordTypesNothing() {
        var pad = pad()
        let points = path("hello", pad.layout)
        _ = pad.down(1, points[0], 0)
        for point in points { _ = pad.move(1, point, 0.1) }
        XCTAssertTrue(pad.cancel(1).isEmpty)
        XCTAssertNil(pad.trail)
    }

    // MARK: iPad
    func testPullingALetterDownTypesItsSign() {
        var pad = pad(820, tablet: true)
        for (letter, sign) in [("q", "1"), ("p", "0"), ("d", "₹"), ("m", ":"), (".", "?"), (",", "!")] as [(Character, String)] {
            let from = centre(pad.layout, letter)
            XCTAssertEqual(typed(slide(&pad, [0, 8, 16, 24, 32].map { CGPoint(x: from.x + $0 / 8, y: from.y + $0) })), [sign])
        }
        let from = centre(pad.layout, "t")
        _ = pad.down(1, from, 0)
        _ = pad.move(1, CGPoint(x: from.x, y: from.y + 30), 0.1)
        let key = pad.letter(under: 1)!
        XCTAssertEqual(pad.sign(key)?.text, "5")
        XCTAssertEqual(pad.sign(key)?.pulled, true)
        // Back up again, it is the letter.
        _ = pad.move(1, from, 0.2)
        XCTAssertEqual(typed(pad.up(1, from, 0.3)), ["t"])
        XCTAssertEqual(swipes(slide(&pad, path("hello", pad.layout))).count, 1)
        XCTAssertEqual(swipes(slide(&pad, path("cold", pad.layout))).count, 1)
    }

    func testBothShiftKeysLight() {
        var pad = pad(820, tablet: true)
        let shift = pad.layout.keys.last { $0.kind == .shift }!.frame
        _ = pad.down(1, CGPoint(x: shift.midX, y: shift.midY), 0)
        XCTAssertEqual(pad.pressed.count, 2)
        XCTAssertEqual(pad.shift, .on)
    }

    func testSwipeSpeed() {
        let layout = layout(), keys = SwipeKeys(layout)!, points = path("international", layout)
        _ = SwipeDecoder.shared
        let start = Date()
        for _ in 0..<20 { _ = SwipeDecoder.shared.words(for: points, on: keys) }
        print(String(format: "%.1f ms per word", Date().timeIntervalSince(start) * 50))
    }
}
