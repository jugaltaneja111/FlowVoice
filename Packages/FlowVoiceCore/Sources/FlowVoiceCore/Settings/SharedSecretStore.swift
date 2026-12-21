import Foundation

/// Migrate the previous shared preference only after verifying Keychain access.
public final class SharedSecretStore: SecretStore, @unchecked Sendable {
    public static let elevenLabsAPIKeyDefaultsKey = "secrets.elevenlabs.apiKey"

    private let keychain: SecretStore
    private let defaults: UserDefaults
    private let lock = NSLock()

    public init(keychain: SecretStore, defaults: UserDefaults) {
        self.keychain = keychain
        self.defaults = defaults
    }

    public static func makeDefault() -> SharedSecretStore {
        let defaults = AppGroupConstants.sharedDefaults
        var stores: [SecretStore] = []
        #if canImport(Security)
        if AppGroupConstants.isAppGroupAvailable {
            stores.append(KeychainSecretStore(accessGroup: AppGroupConstants.resolvedSuiteName))
        }
        #endif
        stores.append(SecretStoreFactory.makeDefault())
        #if canImport(Security)
        stores.append(KeychainSecretStore(service: "com.jugaltaneja.flowvoice.local"))
        #endif
        return SharedSecretStore(keychain: VerifiedKeychains(stores: stores), defaults: defaults)
    }

    public func set(_ value: String, account: String) throws {
        lock.lock()
        defer { lock.unlock() }
        try verifiedWrite(value, account: account)
    }

    private func verifiedWrite(_ value: String, account: String) throws {
        try keychain.set(value, account: account)
        guard try keychain.get(account: account) == value else { throw SecretStoreError.invalidData }
        if account == KeychainAccount.elevenLabsAPIKey {
            defaults.removeObject(forKey: Self.elevenLabsAPIKeyDefaultsKey)
        }
    }

    public func get(account: String) throws -> String? {
        lock.lock()
        defer { lock.unlock() }
        let existing = try keychain.get(account: account)
        if account == KeychainAccount.elevenLabsAPIKey,
           let legacy = defaults.string(forKey: Self.elevenLabsAPIKeyDefaultsKey), !legacy.isEmpty {
            let value = existing ?? legacy
            try verifiedWrite(value, account: account)
            return value
        }
        return existing
    }

    public func delete(account: String) throws {
        lock.lock()
        defer { lock.unlock() }
        try keychain.delete(account: account)
        if account == KeychainAccount.elevenLabsAPIKey {
            defaults.removeObject(forKey: Self.elevenLabsAPIKeyDefaultsKey)
            defaults.synchronize()
        }
    }
}

// Try the signed App Group, the legacy access group and finally the app's
// default Keychain. No credential is written to shared preferences.
struct VerifiedKeychains: SecretStore {
    let stores: [SecretStore]

    private func denied(_ error: Error) -> Bool {
        if case SecretStoreError.unexpectedStatus(-34018) = error { return true }
        return false
    }

    func get(account: String) throws -> String? {
        var readable = false
        for store in stores {
            do {
                let value = try store.get(account: account)
                readable = true
                if let value, !value.isEmpty { return value }
            } catch { if !denied(error) { throw error } }
        }
        guard readable else { throw SecretStoreError.unexpectedStatus(-34018) }
        return nil
    }

    func set(_ value: String, account: String) throws {
        for (index, store) in stores.enumerated() {
            do {
                try store.set(value, account: account)
                guard try store.get(account: account) == value else { throw SecretStoreError.invalidData }
            } catch {
                if denied(error) { continue }
                throw error
            }
            // Clear obsolete copies only after a verified replacement.
            for other in stores.dropFirst(index + 1) {
                if (try? other.get(account: account)) != nil {
                    try other.delete(account: account)
                }
            }
            return
        }
        throw SecretStoreError.unexpectedStatus(-34018)
    }

    func delete(account: String) throws {
        var accessible = false
        for store in stores {
            do {
                try store.delete(account: account)
                accessible = true
            } catch { if !denied(error) { throw error } }
        }
        guard accessible else { throw SecretStoreError.unexpectedStatus(-34018) }
    }
}
