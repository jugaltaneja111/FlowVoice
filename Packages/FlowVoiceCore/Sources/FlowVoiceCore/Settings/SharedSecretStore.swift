import Foundation

/// Reads and writes secrets through the shared Keychain, then mirrors them into
/// the App Group so the keyboard can still load the ElevenLabs key when
/// Flarestore rewrites keychain access groups.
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
        try? keychain.set(value, account: account)
        if account == KeychainAccount.elevenLabsAPIKey {
            defaults.set(value, forKey: Self.elevenLabsAPIKeyDefaultsKey)
            defaults.synchronize()
        }
    }

    public func get(account: String) throws -> String? {
        lock.lock()
        defer { lock.unlock() }
        if let value = try? keychain.get(account: account),
           !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return value
        }
        if account == KeychainAccount.elevenLabsAPIKey {
            let fallback = defaults.string(forKey: Self.elevenLabsAPIKeyDefaultsKey)
            if let fallback, !fallback.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return fallback
            }
        }
        return nil
    }

    public func delete(account: String) throws {
        lock.lock()
        defer { lock.unlock() }
        try? keychain.delete(account: account)
        if account == KeychainAccount.elevenLabsAPIKey {
            defaults.removeObject(forKey: Self.elevenLabsAPIKeyDefaultsKey)
            defaults.synchronize()
        }
    }
}
