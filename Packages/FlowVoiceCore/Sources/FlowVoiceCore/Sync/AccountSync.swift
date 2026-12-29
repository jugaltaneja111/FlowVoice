import Foundation

// Account sync. Windows/Sync/SyncEngine.cs is the same design.
// Items are flat text fields. Each device remembers what it last agreed with the account, so it can
// tell its own edits from edits made elsewhere.

public typealias SyncFields = [String: String]

public protocol SyncSealing {
    func seal(_ id: String, _ fields: SyncFields) throws -> String
    func open(_ id: String, _ body: String) throws -> SyncFields
}

public struct CloudRow: Codable, Sendable {
    public let id: String, body: String, deleted: Bool, rev: Int64
    public init(id: String, body: String, deleted: Bool, rev: Int64) {
        self.id = id; self.body = body; self.deleted = deleted; self.rev = rev
    }
}

public struct CloudChange: Codable, Sendable {
    public let id: String, body: String, deleted: Bool, base: Int64
    public init(id: String, body: String, deleted: Bool, base: Int64) {
        self.id = id; self.body = body; self.deleted = deleted; self.base = base
    }
}

@MainActor public protocol SyncCloud: AnyObject {
    func vault() async throws -> CloudRow?
    func pull(after: Int64) async throws -> [CloudRow]
    /// The new version of each saved item. Items another device changed first are left out.
    func push(_ changes: [CloudChange]) async throws -> [String: Int64]
}

@MainActor public protocol SyncSide: AnyObject {
    var kinds: String { get }
    func handles(_ id: String) -> Bool
    /// `known` tells whether the account already has the item.
    func read(known: (String) -> Bool) throws -> [String: SyncFields]
    /// Nil fields remove the item.
    func apply(_ id: String, _ fields: SyncFields?) throws
    /// The account's version wins. Keep this device's text somewhere the person can find it.
    func keepCopy(_ id: String, _ fields: SyncFields) throws
    /// Saves everything done inside, or nothing.
    func commit(_ changes: () throws -> Void) throws
    func save(_ state: SyncState) throws
    /// Returns when no screen is open that would overwrite what sync brings in.
    func ready() async throws
}

public struct SyncState: Codable, Sendable {
    public struct Seen: Codable, Sendable {
        var rev: Int64
        var fields: SyncFields?      // nil after a deletion
        var unsupported = false      // stored for the account but not shown on this device
    }
    var cursor: Int64 = 0
    public var vault: Int64
    var kinds = ""
    var items: [String: Seen] = [:]
    public init(vault: Int64) { self.vault = vault }
}

public enum SyncProblem: Error, Equatable {
    /// Sync was reset from another device. `empty` when nothing replaced it yet.
    case reset(empty: Bool)
    case manyDeletions(Int)
    case busy
    /// The account sent the same page again.
    case stuck
}

@MainActor public final class SyncEngine {
    public nonisolated static let vaultID = "vault/check"
    public nonisolated static let keyID = "vault/key"
    private let cloud: SyncCloud, side: SyncSide, cipher: SyncSealing
    private var state: SyncState

    public init(cloud: SyncCloud, side: SyncSide, cipher: SyncSealing, state: SyncState) {
        self.cloud = cloud; self.side = side; self.cipher = cipher; self.state = state
    }

    private static func changed(_ local: SyncFields?, _ seen: SyncState.Seen?) -> Bool {
        guard let agreed = seen?.fields else { return local != nil }
        guard let local else { return !(seen?.unsupported ?? false) }
        return local.contains { $0.value != agreed[$0.key] ?? "" }
    }
    private static func matches(_ local: SyncFields, _ remote: SyncFields) -> Bool {
        local.allSatisfy { remote[$0.key] == nil || remote[$0.key] == $0.value }
    }
    private static func overlay(_ under: SyncFields?, _ over: SyncFields) -> SyncFields {
        (under ?? [:]).merging(over) { _, new in new }
    }
    private func read() throws -> [String: SyncFields] {
        try side.read { state.items[$0]?.fields != nil }
    }

    /// Returns true when something on this device changed.
    @discardableResult
    public func run(allowManyDeletions: Bool = false) async throws -> Bool {
        let vault = try await cloud.vault()
        guard let vault, vault.rev == state.vault else { throw SyncProblem.reset(empty: vault == nil) }
        var changedHere = false
        for _ in 0..<6 {
            if state.kinds != side.kinds { state.cursor = 0 }
            // An item can change while its page is being read, so keep only its newest version.
            var newest: [String: CloudRow] = [:]
            var after = state.cursor
            while true {
                let page = try await cloud.pull(after: after)
                guard let last = page.last else { break }
                guard last.rev > after else { throw SyncProblem.stuck }
                for row in page { newest[row.id] = row }
                after = last.rev
            }
            var incoming: [(row: CloudRow, fields: SyncFields?)] = []
            for row in newest.values.sorted(by: { $0.rev < $1.rev }) where row.id != Self.vaultID && side.handles(row.id) {
                if let seen = state.items[row.id], seen.rev >= row.rev, !seen.unsupported { continue }
                incoming.append((row, row.deleted ? nil : try cipher.open(row.id, row.body)))
            }
            if !incoming.isEmpty { try await side.ready() }
            try Task.checkCancellation()
            // Nothing below waits until the changes are saved, so the person cannot edit in between.
            var local = try read()
            let kinds = side.kinds
            if !incoming.isEmpty {
                let before = state
                do { try side.commit {
                    for (row, fields) in incoming {
                        let mine = local[row.id]
                        let edited = Self.changed(mine, state.items[row.id])
                        if let fields {
                            if mine == nil || !Self.matches(mine!, fields) {
                                if let mine, edited { try side.keepCopy(row.id, mine) }
                                try side.apply(row.id, fields)
                                changedHere = true
                            }
                        } else if mine != nil, !edited {
                            try side.apply(row.id, nil)
                            changedHere = true
                        }
                        state.items[row.id] = .init(rev: row.rev, fields: fields)
                    }
                    // What this device now holds, plus fields only other devices use, is what was agreed.
                    local = try read()
                    for (row, fields) in incoming {
                        guard let fields else { continue }
                        if let mine = local[row.id] { state.items[row.id]?.fields = Self.overlay(fields, mine) }
                        else { state.items[row.id]?.unsupported = true }
                    }
                } } catch {
                    // Nothing was saved on this device, so nothing was agreed.
                    state = before
                    throw error
                }
            }
            if !incoming.isEmpty || state.cursor != after || state.kinds != kinds {
                state.cursor = after
                state.kinds = kinds
                try side.save(state)
            }

            var changes: [(id: String, fields: SyncFields?, base: Int64)] = []
            for (id, mine) in local where side.handles(id) && Self.changed(mine, state.items[id]) {
                changes.append((id, Self.overlay(state.items[id]?.fields, mine), state.items[id]?.rev ?? 0))
            }
            let known = state.items.filter { $0.value.fields != nil }
            let gone = known.filter { local[$0.key] == nil && side.handles($0.key) && Self.changed(nil, $0.value) }
            if gone.count > 10, gone.count * 2 > known.count, !allowManyDeletions { throw SyncProblem.manyDeletions(gone.count) }
            changes += gone.map { ($0.key, nil, $0.value.rev) }
            var conflict = false
            var at = 0
            while at < changes.count {
                var batch: [CloudChange] = [], sent: [(id: String, fields: SyncFields?)] = []
                var size = 0
                while at < changes.count, batch.count < 100, batch.isEmpty || size < 400_000 {
                    let change = changes[at]
                    at += 1
                    let body = try change.fields.map { try cipher.seal(change.id, $0) } ?? ""
                    // Too large for the account. It stays on this device.
                    if body.utf8.count > 1_900_000 { continue }
                    size += body.utf8.count
                    batch.append(CloudChange(id: change.id, body: body, deleted: change.fields == nil, base: change.base))
                    sent.append((change.id, change.fields))
                }
                if batch.isEmpty { continue }
                let saved = try await cloud.push(batch)
                for item in sent {
                    if let rev = saved[item.id] { state.items[item.id] = .init(rev: rev, fields: item.fields) }
                    else { conflict = true }
                }
                try side.save(state)
            }
            if !conflict { return changedHere }
            // Another device got there first. Read everything again, then retry.
            state.cursor = 0
        }
        throw SyncProblem.busy
    }

    /// Brings back items missing from this device instead of deleting them everywhere.
    public func restoreMissing() throws {
        let local = try read()
        for (id, seen) in state.items where seen.fields != nil && local[id] == nil { state.items[id] = nil }
        state.cursor = 0
        try side.save(state)
    }
}

/// The secret everything is encrypted with. It is kept in the account (`keyID`), readable only after
/// signing in, so signing in is all a new device needs.
public enum AccountCode {
    private static let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")

    public static func make() -> String {
        var random = SystemRandomNumberGenerator()
        return encode((0..<16).map { _ in UInt8.random(in: .min ... .max, using: &random) })
    }
    public static func encode(_ secret: [UInt8]) -> String {
        var text: [Character] = []
        var buffer = 0, bits = 0
        func add(_ value: Int) {
            if text.count % 6 == 5 { text.append("-") }
            text.append(alphabet[value & 31])
        }
        for byte in secret {
            buffer = (buffer << 8) | Int(byte)
            bits += 8
            while bits >= 5 { bits -= 5; add(buffer >> bits); buffer &= (1 << bits) - 1 }
        }
        if bits > 0 { add(buffer << (5 - bits)) }
        return String(text)
    }
    public static func decode(_ code: String) -> [UInt8]? {
        var result: [UInt8] = []
        var buffer = 0, bits = 0, count = 0
        for raw in code.uppercased() where raw != "-" && !raw.isWhitespace {
            let letter: Character = raw == "O" ? "0" : raw == "I" || raw == "L" ? "1" : raw
            guard let value = alphabet.firstIndex(of: letter) else { return nil }
            count += 1
            buffer = (buffer << 5) | value
            bits += 5
            if bits >= 8 { bits -= 8; result.append(UInt8(buffer >> bits)); buffer &= (1 << bits) - 1 }
        }
        return count == 26 && result.count == 16 && buffer == 0 ? result : nil
    }
}

#if canImport(CryptoKit)
import CryptoKit

/// Everything is encrypted on the device with a key made from the account code.
public struct SyncCipher: SyncSealing {
    private let key: SymmetricKey, names: SymmetricKey
    private let owner: String

    public init?(code: String, account: String) {
        guard let secret = AccountCode.decode(code) else { return nil }
        let owner = account.lowercased()
        func derive(_ purpose: String) -> SymmetricKey {
            HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: secret), salt: Data("FlowVoice sync v1".utf8),
                                   info: Data((purpose + ":" + owner).utf8), outputByteCount: 32)
        }
        self.owner = owner
        key = derive("items")
        names = derive("names")
    }
    /// The same phrase gets the same id on every device, without revealing the phrase.
    public func name(_ kind: String, _ phrase: String) -> String {
        let plain = phrase.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping.lowercased()
        let code = HMAC<SHA256>.authenticationCode(for: Data((kind + ":" + plain).utf8), using: names)
        return kind + "/" + code.prefix(16).map { String(format: "%02x", $0) }.joined()
    }
    private func bound(_ id: String) -> Data { Data((owner + "\n" + id).utf8) }

    public func seal(_ id: String, _ fields: SyncFields) throws -> String {
        let box = try AES.GCM.seal(JSONEncoder().encode(fields), using: key, authenticating: bound(id))
        return box.combined!.base64EncodedString()
    }
    public func open(_ id: String, _ body: String) throws -> SyncFields {
        guard let data = Data(base64Encoded: body) else { throw CocoaError(.coderReadCorrupt) }
        let plain = try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key, authenticating: bound(id))
        return try JSONDecoder().decode(SyncFields.self, from: plain)
    }
}
#endif
