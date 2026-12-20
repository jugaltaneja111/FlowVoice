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
        SharedSecretStore(
            keychain: SecretStoreFactory.makeDefault(),
            defaults: AppGroupConstants.sharedDefaults
        )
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
