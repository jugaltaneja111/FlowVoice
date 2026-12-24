import XCTest
@testable import FlowVoiceCore

final class EmojiCatalogTests: XCTestCase {
    func testEveryEmojiIsOneCharacterAndListedOnce() {
        let groups = EmojiCatalog.load()
        XCTAssertEqual(groups.count, EmojiCatalog.titles.count)
        let all = groups.flatMap { $0 }
        XCTAssertGreaterThan(all.count, 1800)
        XCTAssertEqual(Set(all.map(\.text)).count, all.count)
        for emoji in all {
            XCTAssertFalse(emoji.name.isEmpty)
            XCTAssertFalse(emoji.name.contains { "\"<>".contains($0) }, emoji.name)
        }
        XCTAssertEqual(groups[0].first?.text, "😀")
        XCTAssertTrue(all.first { $0.text == "👍" }!.hasTones)
        XCTAssertFalse(all.first { $0.text == "😀" }!.hasTones)
    }

    func testSearch() {
        let all = EmojiCatalog.load().flatMap { $0 }
        func first(_ query: String) -> String? { EmojiCatalog.search(query, in: all).first?.text }
        XCTAssertEqual(first("rocket"), "🚀")
        XCTAssertEqual(first("thumbs up"), "👍")
        XCTAssertEqual(first("Red Heart"), "❤️")
        XCTAssertEqual(first("heart"), "❤️")
        XCTAssertEqual(first("india"), "🇮🇳")
        XCTAssertTrue(EmojiCatalog.search("lol", in: all).contains { $0.text == "😂" })
        XCTAssertTrue(EmojiCatalog.search("  ", in: all).isEmpty)
        XCTAssertTrue(EmojiCatalog.search("zzzz", in: all).isEmpty)
    }

    func testRecentsPutTheLatestFirst() {
        XCTAssertEqual(EmojiCatalog.recents(["a", "b", "c"], adding: "c"), ["c", "a", "b"])
        XCTAssertEqual(EmojiCatalog.recents(["a", "b"], adding: "c", limit: 2), ["c", "a"])
    }

    func testEmojiKey() {
        var pad = KeyPad(width: 393) { KeyboardLayout(page: $0, width: 393, sizes: .fitting(width: 393, landscape: false), emoji: true) }
        let frame = pad.layout.keys.first { $0.kind == .emoji }!.frame
        let point = CGPoint(x: frame.midX, y: frame.midY)
        XCTAssertEqual(pad.down(1, point, 0), [.press])
        XCTAssertEqual(pad.up(1, point, 0.1), [.emoji])
    }
}
