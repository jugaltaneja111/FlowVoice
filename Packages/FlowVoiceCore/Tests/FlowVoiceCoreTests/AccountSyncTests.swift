import XCTest
@testable import FlowVoiceCore

private struct Plain: SyncSealing {
    func seal(_ id: String, _ fields: SyncFields) throws -> String { try JSONEncoder().encode(fields).base64EncodedString() }
    func open(_ id: String, _ body: String) throws -> SyncFields {
        try JSONDecoder().decode(SyncFields.self, from: Data(base64Encoded: body)!)
    }
}

@MainActor private final class Server: SyncCloud {
    var rows: [String: CloudRow] = [:], rev: Int64 = 0
    var pause: (() async throws -> Void)?
    var pushes = 0, repeats = false
    func vault() async throws -> CloudRow? { rows[SyncEngine.vaultID] }
    func pull(after: Int64) async throws -> [CloudRow] {
        try await pause?()
        return Array(rows.values.filter { repeats || $0.rev > after }.sorted { $0.rev < $1.rev }.prefix(7))
    }
    func push(_ changes: [CloudChange]) async throws -> [String: Int64] {
        try await pause?()
        pushes += 1
        var result: [String: Int64] = [:]
        for change in changes where (rows[change.id]?.rev ?? 0) == change.base {
            rev += 1
            rows[change.id] = CloudRow(id: change.id, body: change.body, deleted: change.deleted, rev: rev)
            result[change.id] = rev
        }
        return result
    }
}

@MainActor private final class Device: SyncSide {
    var items: [String: SyncFields] = [:], copies: [String] = [], saved: Data?
    var allowed = "hist note snip"
    var full = false
    let own: Set<String>
    init(_ own: Set<String>) { self.own = own }
    var kinds: String { allowed }
    func handles(_ id: String) -> Bool { allowed.contains(id.prefix { $0 != "/" }) }
    func read(known: (String) -> Bool) throws -> [String: SyncFields] { items.mapValues { $0.filter { own.contains($0.key) } } }
    func apply(_ id: String, _ fields: SyncFields?) throws {
        if fields?["text"] != "refuse" { items[id] = fields?.filter { own.contains($0.key) } }
    }
    func keepCopy(_ id: String, _ fields: SyncFields) throws { copies.append(fields["text"]!) }
    func commit(_ changes: () throws -> Void) throws {
        let before = items
        do { try changes(); if full { throw CocoaError(.fileWriteOutOfSpace) } } catch { items = before; throw error }
    }
    func save(_ state: SyncState) throws { saved = try JSONEncoder().encode(state) }
    func ready() async throws {}
    var view: String { items.sorted { $0.key < $1.key }.map { $0.key + "=" + ($0.value["text"] ?? "") }.joined(separator: "|") }
}

private struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 { state = state &* 6364136223846793005 &+ 1442695040888963407; return (state ^ (state >> 29)) &* 0x9E3779B97F4A7C15 }
}

final class AccountSyncTests: XCTestCase {
    @MainActor private func engine(_ server: Server, _ device: Device) -> SyncEngine {
        SyncEngine(cloud: server, side: device, cipher: Plain(), state: SyncState(vault: 1))
    }

    @MainActor func testDevicesAgreeAfterRandomEdits() async throws {
        for seed in 1...60 {
            var random = Seeded(state: UInt64(seed) &* 7919)
            let server = Server()
            _ = try await server.push([CloudChange(id: SyncEngine.vaultID, body: "x", deleted: false, base: 0)])
            // The third device has a field the others do not know, and the second may start with history switched off.
            let devices = [Device(["text"]), Device(["text"]), Device(["text", "extra"])]
            if seed % 2 == 0 { devices[1].allowed = "note snip" }
            var engines = devices.map { engine(server, $0) }
            var n = 0
            func edit(_ device: Device) {
                n += 1
                let id = ["hist/", "note/", "snip/"].randomElement(using: &random)! + String(Int.random(in: 0..<9, using: &random))
                if Int.random(in: 0..<4, using: &random) == 0 { device.items[id] = nil; return }
                device.items[id, default: [:]]["text"] = "t\(n)"
                if device === devices[2] { device.items[id]!["extra"] = "e\(n)" }
            }
            for _ in 0..<60 {
                let i = Int.random(in: 0..<3, using: &random)
                edit(devices[i])
                if Int.random(in: 0..<3, using: &random) == 0 {
                    let j = (i + 1) % 3
                    var once = false
                    // Both this device and another one change while this sync is part way through.
                    server.pause = {
                        if once || Bool.random(using: &random) { return }
                        once = true
                        edit(devices[i])
                        edit(devices[j])
                        try await engines[j].run(allowManyDeletions: true)
                    }
                    try await engines[i].run(allowManyDeletions: true)
                    server.pause = nil
                }
                if Int.random(in: 0..<10, using: &random) == 0, let saved = devices[i].saved {
                    engines[i] = SyncEngine(cloud: server, side: devices[i], cipher: Plain(),
                                            state: try JSONDecoder().decode(SyncState.self, from: saved))
                }
            }
            devices[1].allowed = "hist note snip"
            for _ in 0..<3 { for engine in engines { try await engine.run(allowManyDeletions: true) } }
            XCTAssertEqual(devices[0].view, devices[1].view, "seed \(seed)")
            XCTAssertEqual(devices[1].view, devices[2].view, "seed \(seed)")
            let pushes = server.pushes
            for engine in engines { let again = try await engine.run(); XCTAssertFalse(again) }
            XCTAssertEqual(server.pushes, pushes)

            let late = Device(["text"])
            let first = devices[0].items.keys.first
            if let first { late.items[first] = ["text": "mine"] }
            try await engine(server, late).run()
            XCTAssertEqual(late.view, devices[0].view)
            XCTAssertTrue(first == nil || late.copies.contains("mine"))
        }
    }

    @MainActor func testLostDataUnknownFieldsAndReset() async throws {
        let server = Server()
        _ = try await server.push([CloudChange(id: SyncEngine.vaultID, body: "x", deleted: false, base: 0)])
        let plain = Device(["text"]), rich = Device(["text", "extra"])
        let one = engine(server, plain), two = engine(server, rich)
        for n in 0..<20 { plain.items["snip/\(n)"] = ["text": "m"] }
        try await one.run()
        let full = plain.view
        plain.items = [:]
        do { try await one.run(); XCTFail("Deleted everything") } catch { XCTAssertEqual(error as? SyncProblem, .manyDeletions(20)) }
        try one.restoreMissing()
        try await one.run()
        XCTAssertEqual(plain.view, full)

        rich.items["note/x"] = ["text": "a", "extra": "keep"]
        try await two.run(); try await one.run()
        plain.items["note/x"]!["text"] = "b"
        try await one.run(); try await two.run()
        XCTAssertEqual(rich.items["note/x"], ["text": "b", "extra": "keep"])
        rich.items["note/x"]!["text"] = ""
        try await two.run(); try await one.run()
        XCTAssertEqual(plain.items["note/x"]!["text"], "")

        rich.items["note/r"] = ["text": "refuse"]
        try await two.run(); try await one.run(); try await one.run(); try await two.run()
        XCTAssertNotNil(rich.items["note/r"])

        server.rows = [:]
        do { try await one.run(); XCTFail("Ignored reset") } catch { XCTAssertEqual(error as? SyncProblem, .reset(empty: true)) }
    }

    @MainActor func testFailedSaveAndRepeatedPage() async throws {
        let server = Server()
        _ = try await server.push([CloudChange(id: SyncEngine.vaultID, body: "x", deleted: false, base: 0)])
        let first = Device(["text"]), second = Device(["text"])
        for i in 0..<12 { first.items["note/\(i)"] = ["text": "t\(i)"] }
        try await engine(server, first).run()
        let sync = engine(server, second)
        second.full = true
        do { try await sync.run(); XCTFail("The failed save was not reported") } catch is CocoaError {}
        XCTAssertTrue(second.items.isEmpty)
        // The same engine must not believe it holds what was never saved, or it would delete it everywhere.
        second.full = false
        let pushes = server.pushes
        try await sync.run(allowManyDeletions: true)
        XCTAssertEqual(second.view, first.view)
        XCTAssertEqual(server.pushes, pushes)

        server.repeats = true
        do { try await engine(server, second).run(); XCTFail("Kept reading the same page") }
        catch let problem as SyncProblem { XCTAssertEqual(problem, .stuck) }
    }

    func testAccountCode() {
        let secret = (0..<16).map { UInt8($0 * 17) }
        XCTAssertEqual(AccountCode.encode(secret), code)
        XCTAssertEqual(AccountCode.decode(code.lowercased().replacingOccurrences(of: "0", with: "o").replacingOccurrences(of: "-", with: " ")), secret)
        XCTAssertNil(AccountCode.decode(String(code.dropLast())))
        XCTAssertNil(AccountCode.decode(""))
        XCTAssertNotEqual(AccountCode.make(), AccountCode.make())
    }

    // The same values as SyncCheck in Windows/Sync/SyncEngine.cs.
    private let code = "008J4-CT4AN-K7F24-SNAXW-SQFEZ-W"
    #if canImport(CryptoKit)
    func testReadsWhatWindowsWrites() throws {
        let account = "11111111-2222-4333-8444-555555555555"
        let cipher = try XCTUnwrap(SyncCipher(code: code, account: account.uppercased()))
        XCTAssertEqual(cipher.name("dict", " Kal "), "dict/8c48db3357e72d5e7059a73cc39c72e2")
        let fields = ["text": "कल \"GST\" <a> & é 😀\n", "created": "1766400000123"]
        let windows = "AAECAwQFBgcICQoLIMe01jA/7l5N0zJo10XI6iUo5hbXc2bepOSX6srei137Gkvmfinyc0iX51iSZMGvr2FkCyJ1lLRJugfY3IAJWKtSCGg0Zyv9PFJylnHeqZs73LZW6wePpu5Rr0RDlcH/VYP1aweqRGOu/PsS/R58RIuqcxeB4wRVKMGIfw=="
        XCTAssertEqual(try cipher.open("hist/abc", windows), fields)
        let body = try cipher.seal("hist/abc", fields)
        XCTAssertEqual(try cipher.open("hist/abc", body), fields)
        XCTAssertThrowsError(try cipher.open("hist/abd", body))
        XCTAssertThrowsError(try SyncCipher(code: AccountCode.make(), account: account)!.open("hist/abc", body))
        XCTAssertThrowsError(try SyncCipher(code: code, account: UUID().uuidString)!.open("hist/abc", body))
    }
    #endif
}
