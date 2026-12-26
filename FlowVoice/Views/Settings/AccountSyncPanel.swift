import SwiftUI
import SwiftData
import FlowVoiceCore

@MainActor private final class RestCloud: SyncCloud {
    private let table = "/rest/v1/flowvoice_items"
    private func rows(_ query: String) async throws -> [CloudRow] {
        let data = try await DevicePilot.shared.request("GET", table + "?select=id,body,deleted,rev&" + query)
        return try JSONDecoder().decode([CloudRow].self, from: data)
    }
    func vault() async throws -> CloudRow? { try await rows("id=eq." + SyncEngine.vaultID).first }
    func key() async throws -> String? {
        guard let row = try await rows("id=eq." + SyncEngine.keyID).first, !row.deleted else { return nil }
        return row.body
    }
    func pull(after: Int64) async throws -> [CloudRow] { try await rows("rev=gt.\(after)&order=rev&limit=100") }
    func push(_ changes: [CloudChange]) async throws -> [String: Int64] {
        struct Saved: Decodable { let id: String; let rev: Int64? }
        let data = try await DevicePilot.shared.request("POST", "/rest/v1/rpc/flowvoice_push", JSONEncoder().encode(["items": changes]))
        return try JSONDecoder().decode([Saved].self, from: data).reduce(into: [:]) { $0[$1.id] = $1.rev }
    }
    func wipe() async throws { _ = try await DevicePilot.shared.request("DELETE", table + "?rev=gt.0") }
}

@MainActor final class AccountSync: ObservableObject {
    static let shared = AccountSync()
    @Published var message = ""
    @Published private(set) var working = false
    @Published private(set) var noKey = false
    @Published private(set) var missing = 0
    @Published private(set) var linked: Bool
    /// Goes up when synced changes arrive.
    @Published private(set) var arrivals = 0

    private let cloud = RestCloud()
    private let store = KeychainSecretStore(service: "com.jugaltaneja.flowvoice.session")
    private let codeAccount = "sync-code"
    private static let sharedKey = "sync-key-shared"
    private var rejoin = false
    private let stateFile = URL.applicationSupportDirectory.appendingPathComponent("FlowVoiceSync.dat")
    private var engine: SyncEngine?
    private var side: PhoneSyncSide?
    private var soon: Task<Void, Never>?

    init() { linked = FileManager.default.fileExists(atPath: stateFile.path) }

    private var code: String? { try? store.get(account: codeAccount) }

    private func cipher(_ code: String) throws -> SyncCipher {
        guard let owner = DevicePilot.shared.owner else { throw URLError(.userAuthenticationRequired) }
        guard let cipher = SyncCipher(code: code, account: owner) else { throw CocoaError(.coderInvalidValue) }
        return cipher
    }
    private func context() throws -> (AppModel, ModelContext) {
        guard let model = AppModel.current, let context = model.syncContext else { throw CocoaError(.featureUnsupported) }
        return (model, context)
    }
    private func link(_ code: String, _ vault: Int64) throws {
        let (model, context) = try context()
        let cipher = try cipher(code)
        try store.set(code, account: codeAccount)
        try PhoneSyncSide(model: model, context: context, cipher: cipher, stateFile: stateFile).save(SyncState(vault: vault))
        engine = nil
        linked = true; noKey = false; missing = 0
    }
    private func forget() {
        try? FileManager.default.removeItem(at: stateFile)
        try? store.delete(account: codeAccount)
        UserDefaults.standard.removeObject(forKey: Self.sharedKey)
        engine = nil
        linked = false; missing = 0
    }
    private func exchange(quiet: Bool = false, allowManyDeletions: Bool = false) async throws {
        if engine == nil {
            let (model, context) = try context()
            guard let code else { throw CocoaError(.fileReadNoPermission) }
            let cipher = try cipher(code)
            let side = PhoneSyncSide(model: model, context: context, cipher: cipher, stateFile: stateFile)
            engine = SyncEngine(cloud: cloud, side: side, cipher: cipher, state: try PhoneSyncSide.loadState(stateFile, cipher))
            self.side = side
        }
        // Accounts started by 2.1.0 do not hold their key yet.
        if !UserDefaults.standard.bool(forKey: Self.sharedKey), let code {
            if let vault = try await cloud.vault(), (try? cipher(code).open(vault.id, vault.body)) != nil, try await cloud.key() == nil {
                _ = try await cloud.push([CloudChange(id: SyncEngine.keyID, body: code, deleted: false, base: 0)])
            }
            UserDefaults.standard.set(true, forKey: Self.sharedKey)
        }
        side?.patience = quiet ? 5 : 40
        if try await engine!.run(allowManyDeletions: allowManyDeletions) { arrivals += 1 }
        missing = 0
        message = "Up to date · " + Date().formatted(date: .omitted, time: .shortened)
    }
    private func perform(_ start: String, quiet: Bool = false, _ work: @escaping @MainActor () async throws -> Void) async {
        guard !working, DevicePilot.shared.owner != nil else { return }
        working = true
        if !quiet { message = start }
        defer {
            working = false
            if rejoin { rejoin = false; Task { await connect(create: false) } }
        }
        do { try await work() }
        catch let problem as SyncProblem {
            engine = nil
            switch problem {
            case .reset(let empty):
                forget()
                rejoin = !empty
                message = empty ? "The account copy was deleted on another device. Data on this iPhone is unchanged. Turn on sync to start again."
                    : "Sync was restarted on another device. Connecting again…"
            case .manyDeletions(let count):
                missing = count
                message = "\(count) items are missing on this iPhone. Choose what to do before sync continues."
            case .busy, .stuck: message = "Something is still being prepared. FlowVoice will try again."
            }
        } catch is OpenEditor {
            engine = nil
            message = "Close the open note or meeting to finish syncing."
        } catch {
            engine = nil
            message = DevicePilot.shared.owner == nil ? "Session ended. Sign in again to sync."
                : "Sync could not finish. Your data is safe on this iPhone and FlowVoice will try again."
        }
    }

    /// Syncs without interrupting. Called when the app opens, every minute while it is open and after edits.
    func quietly() async {
        guard linked, missing == 0, AppModel.current?.recorder.isRecording == false, AppModel.current?.processingIDs.isEmpty == true else { return }
        await perform("", quiet: true) { try await self.exchange(quiet: true) }
    }
    func afterEdit() {
        guard linked else { return }
        soon?.cancel()
        soon = Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if !Task.isCancelled { soon = nil; await quietly() }
        }
    }
    func now() async { await perform("Syncing…") { try await self.exchange() } }

    /// The first device creates the account key. Later devices read it after signing in.
    func connect(create: Bool) async {
        await perform("Checking your account…") {
            for _ in 0..<2 {
                if let vault = try await self.cloud.vault() {
                    // An app that was reinstalled can still have the key.
                    let known = self.code.flatMap { old in (try? self.cipher(old).open(vault.id, vault.body)) == nil ? nil : old }
                    let shared = known == nil ? try await self.cloud.key() : known
                    guard let code = shared else {
                        self.noKey = true
                        self.message = "Your account was set up by an earlier version. Update FlowVoice on the device that already syncs, open it once, then choose Try again here."
                        return
                    }
                    _ = try self.cipher(code).open(vault.id, vault.body)
                    try self.link(code, vault.rev)
                    return try await self.exchange()
                }
                self.noKey = false
                guard create else { self.message = ""; return }
                let code = AccountCode.make()
                let check = try self.cipher(code).seal(SyncEngine.vaultID, ["check": "flowvoice"])
                // Saved together, so an account never has data without its key. If another device was first, use its key.
                _ = try await self.cloud.push([CloudChange(id: SyncEngine.vaultID, body: check, deleted: false, base: 0),
                                               CloudChange(id: SyncEngine.keyID, body: code, deleted: false, base: 0)])
            }
        }
    }
    func bringBack() async {
        await perform("Restoring…") {
            if self.engine == nil { do { try await self.exchange() } catch SyncProblem.manyDeletions { } }
            try self.engine?.restoreMissing()
            try await self.exchange()
        }
    }
    func deleteEverywhere() async { await perform("Syncing…") { try await self.exchange(allowManyDeletions: true) } }
    func stop() {
        guard !working else { return }
        forget()
        message = "Sync is off on this iPhone. Your data stays here and in your account."
    }
    func wipe() async {
        await perform("Deleting…") {
            try await self.cloud.wipe()
            self.forget()
            self.noKey = false
            self.message = "Your account copy is deleted. Data on this iPhone is unchanged."
        }
    }
}

struct AccountSyncPanel: View {
    @ObservedObject var pilot: DevicePilot
    @ObservedObject private var sync = AccountSync.shared
    @State private var confirmWipe = false

    var body: some View {
        Section {
            if let email = pilot.email {
                HStack(spacing: 14) {
                    AsyncImage(url: pilot.picture) { $0.resizable().scaledToFill() } placeholder: {
                        Text((pilot.name ?? email).prefix(1).uppercased())
                            .font(.title2.weight(.semibold)).foregroundStyle(.white)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(Color.accentColor.gradient)
                    }
                    .frame(width: 52, height: 52).clipShape(Circle()).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        if let name = pilot.name { Text(name).font(.headline) }
                        Text(email).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                controls
                Button("Sign out") { pilot.logout() }
            } else {
                Text("Optional. FlowVoice works on this iPhone without an account. Sign in with the same Google account on each device to keep them the same. The first account you use is linked to this iPhone.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("Sign in with Google") { pilot.login() }
            }
            if pilot.working || sync.working { ProgressView() }
            ForEach([pilot.message, sync.message].filter { !$0.isEmpty }, id: \.self) {
                Text($0).font(.footnote).foregroundStyle(.secondary)
            }
            Link("Privacy policy", destination: URL(string: "https://flowvoice.jtlab.in/privacy")!)
            Link("Terms of service", destination: URL(string: "https://flowvoice.jtlab.in/terms")!)
        } header: { Text("Your account") }
        .disabled(pilot.working || sync.working)
        .confirmationDialog("Delete everything FlowVoice stored in your account? Data on each device stays. Other devices stop syncing.",
                            isPresented: $confirmWipe, titleVisibility: .visible) {
            Button("Delete account copy", role: .destructive) { Task { await sync.wipe() } }
        }
    }

    @ViewBuilder private var controls: some View {
        if sync.noKey, !sync.linked {
            Button("Try again") { Task { await sync.connect(create: true) } }
            Button("Delete account copy and start over", role: .destructive) { confirmWipe = true }
        } else if !sync.linked {
            Text("Sync keeps your API keys, settings, dictionary, snippets, history, notes and meeting text the same on every device you sign in to. Everything is encrypted on this iPhone first, and only your Google sign-in opens it. Recordings, the speech engine choice and language stay on each device. Deleting an item deletes it on all of them.")
                .font(.footnote).foregroundStyle(.secondary)
            Button("Turn on sync") { Task { await sync.connect(create: true) } }
        } else if sync.missing > 0 {
            Button("Bring them back") { Task { await sync.bringBack() } }
            Button("Delete them everywhere", role: .destructive) { Task { await sync.deleteEverywhere() } }
        } else {
            Button("Sync now") { Task { await sync.now() } }
            Button("Stop on this iPhone") { sync.stop() }
            Button("Delete account copy", role: .destructive) { confirmWipe = true }
        }
    }
}
