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
    @Published private(set) var needsCode = false
    @Published private(set) var missing = 0
    @Published private(set) var linked: Bool
    /// Goes up when synced changes arrive.
    @Published private(set) var arrivals = 0

    private let cloud = RestCloud()
    private let store = KeychainSecretStore(service: "com.jugaltaneja.flowvoice.session")
    private let codeAccount = "sync-code"
    private let stateFile = URL.applicationSupportDirectory.appendingPathComponent("FlowVoiceSync.dat")
    private var engine: SyncEngine?
    private var side: PhoneSyncSide?
    private var soon: Task<Void, Never>?

    init() { linked = FileManager.default.fileExists(atPath: stateFile.path) }

    var code: String? { try? store.get(account: codeAccount) }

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
        linked = true; needsCode = false; missing = 0
    }
    private func forget() {
        try? FileManager.default.removeItem(at: stateFile)
        try? store.delete(account: codeAccount)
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
        side?.patience = quiet ? 5 : 40
        if try await engine!.run(allowManyDeletions: allowManyDeletions) { arrivals += 1 }
        missing = 0
        message = "Up to date · " + Date().formatted(date: .omitted, time: .shortened)
    }
    private func perform(_ start: String, quiet: Bool = false, _ work: @escaping @MainActor () async throws -> Void) async {
        guard !working, DevicePilot.shared.owner != nil else { return }
        working = true
        if !quiet { message = start }
        defer { working = false }
        do { try await work() }
        catch let problem as SyncProblem {
            engine = nil
            switch problem {
            case .reset(let empty):
                forget()
                needsCode = !empty
                message = empty ? "The account copy was deleted on another device. Data on this iPhone is unchanged. Turn on sync to start again."
                    : "Sync was restarted on another device. Enter the new recovery code."
            case .manyDeletions(let count):
                missing = count
                message = "\(count) items are missing on this iPhone. Choose what to do before sync continues."
            case .busy: message = "Something is still being prepared. FlowVoice will try again."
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

    /// The first device creates the recovery code. Later devices ask for it once.
    func start() async {
        await perform("Checking your account…") {
            if let vault = try await self.cloud.vault() {
                // A reinstalled app can still have its code.
                if let old = self.code, (try? self.cipher(old).open(vault.id, vault.body)) != nil {
                    try self.link(old, vault.rev)
                    return try await self.exchange()
                }
                self.needsCode = true
                self.message = "Your account already has data. Enter the recovery code from your other device."
                return
            }
            let code = RecoveryCode.make()
            let body = try self.cipher(code).seal(SyncEngine.vaultID, ["check": "flowvoice"])
            let saved = try await self.cloud.push([CloudChange(id: SyncEngine.vaultID, body: body, deleted: false, base: 0)])
            guard let rev = saved[SyncEngine.vaultID] else {
                self.needsCode = true
                self.message = "Another device just turned on sync. Enter its recovery code."
                return
            }
            try self.link(code, rev)
            try await self.exchange()
        }
    }
    func join(_ typed: String) async {
        await perform("Checking the code…") {
            guard let secret = RecoveryCode.decode(typed) else { self.message = "Check the code. It has 26 letters and numbers."; return }
            guard let vault = try await self.cloud.vault() else {
                self.needsCode = false
                self.message = "Your account is empty. Turn on sync to start."
                return
            }
            let code = RecoveryCode.encode(secret)
            guard (try? self.cipher(code).open(vault.id, vault.body)) != nil else { self.message = "That code does not match this account."; return }
            try self.link(code, vault.rev)
            try await self.exchange()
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
            self.needsCode = false
            self.message = "Your account copy is deleted. Data on this iPhone is unchanged."
        }
    }
}

struct AccountSyncPanel: View {
    @ObservedObject var pilot: DevicePilot
    @ObservedObject private var sync = AccountSync.shared
    @State private var typed = ""
    @State private var showCode = false
    @State private var confirmWipe = false

    var body: some View {
        Section {
            if let email = pilot.email {
                Text(email)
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
        if sync.needsCode {
            TextField("Recovery code", text: $typed)
                .textInputAutocapitalization(.characters).autocorrectionDisabled().font(.body.monospaced())
            Button("Connect this iPhone") { Task { await sync.join(typed); if sync.linked { typed = "" } } }
            Button("I lost my code", role: .destructive) { confirmWipe = true }
        } else if !sync.linked {
            Text("Sync keeps your API keys, settings, dictionary, snippets, history, notes and meeting text the same on every device you sign in to. Everything is encrypted on this iPhone first, so only your devices can read it. Recordings, the speech engine choice and language stay on each device. Deleting an item deletes it on all of them.")
                .font(.footnote).foregroundStyle(.secondary)
            Button("Turn on sync") { Task { await sync.start(); showCode = sync.linked } }
        } else if sync.missing > 0 {
            Button("Bring them back") { Task { await sync.bringBack() } }
            Button("Delete them everywhere", role: .destructive) { Task { await sync.deleteEverywhere() } }
        } else {
            if showCode, let code = sync.code {
                Text(code).font(.body.monospaced()).textSelection(.enabled)
                Text("Save this somewhere safe. You need it once on each new device. If you lose it and all your devices, the account copy cannot be opened.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("Copy code") { UIPasteboard.general.string = code }
            }
            Button("Sync now") { Task { await sync.now() } }
            Button(showCode ? "Hide code" : "Show recovery code") { showCode.toggle() }
            Button("Stop on this iPhone") { sync.stop() }
            Button("Delete account copy", role: .destructive) { confirmWipe = true }
        }
    }
}
