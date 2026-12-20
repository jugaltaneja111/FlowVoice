import Foundation

/// Runtime App Group resolution for sideloaders such as Flarestore.
///
/// Flarestore re-signs both `FlowVoice.app` and `FlowVoiceKeyboard.appex` with
/// the App Group IDs from the user's `.mobileprovision`. Hardcoding
/// `group.com.jugaltaneja.flowvoice` then fails because the rewritten
/// entitlement no longer matches. This follows Tapbook's proven pattern:
/// read `embedded.mobileprovision` from the current bundle and, when running
/// inside the keyboard appex, from the containing `.app`.
public struct AppGroupResolution: Equatable, Sendable {
    public var resolvedID: String
    public var profileCandidates: [String]
    public var allCandidates: [String]
    public var isAvailable: Bool
    public var keychainAccessGroups: [String]
    public var teamIdentifier: String?
    public var keychainAccessGroup: String?

    public init(
        resolvedID: String,
        profileCandidates: [String],
        allCandidates: [String],
        isAvailable: Bool,
        keychainAccessGroups: [String] = [],
        teamIdentifier: String? = nil,
        keychainAccessGroup: String? = nil
    ) {
        self.resolvedID = resolvedID
        self.profileCandidates = profileCandidates
        self.allCandidates = allCandidates
        self.isAvailable = isAvailable
        self.keychainAccessGroups = keychainAccessGroups
        self.teamIdentifier = teamIdentifier
        self.keychainAccessGroup = keychainAccessGroup
    }
}

public enum SharedContainer {
    public static let preferredGroupID = "group.com.jugaltaneja.flowvoice"

    private static let cacheLock = NSLock()
    private static var cachedResolution: AppGroupResolution?

    /// Tests substitute group containers. Production leaves this nil.
    public static var groupDirectoryOverride: ((String) -> URL?)?
    public static var userDefaultsOverride: ((String) -> UserDefaults?)?

    public static func resetCache() {
        cacheLock.lock()
        cachedResolution = nil
        cacheLock.unlock()
    }

    public static func resolution(bundle: Bundle = .main, fileManager: FileManager = .default) -> AppGroupResolution {
        cacheLock.lock()
        if let cachedResolution, groupDirectoryOverride == nil, userDefaultsOverride == nil {
            cacheLock.unlock()
            return cachedResolution
        }
        cacheLock.unlock()

        let resolved = resolve(bundle: bundle, fileManager: fileManager)
        if groupDirectoryOverride == nil, userDefaultsOverride == nil {
            cacheLock.lock()
            cachedResolution = resolved
            cacheLock.unlock()
        }
        return resolved
    }

    /// Profile groups first, sorted so the app and the keyboard choose the same one,
    /// then `ALTAppGroups`, then the built-in id.
    public static func candidateGroupIDs(bundle: Bundle = .main) -> [String] {
        var fromProfiles: [String] = []
        for candidate in provisionBundles(startingFrom: bundle) {
            fromProfiles.append(contentsOf: groups(inProvisionOf: candidate))
        }
        var ids = uniqueGroupIDs(fromProfiles).sorted()
        if let listed = bundle.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] {
            ids.append(contentsOf: listed)
        }
        if let appBundle = containingAppBundle(from: bundle),
           let listed = appBundle.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] {
            ids.append(contentsOf: listed)
        }
        ids.append(preferredGroupID)
        return uniqueGroupIDs(ids)
    }

    public static func profileGroupIDs(bundle: Bundle = .main) -> [String] {
        var fromProfiles: [String] = []
        for candidate in provisionBundles(startingFrom: bundle) {
            fromProfiles.append(contentsOf: groups(inProvisionOf: candidate))
        }
        return uniqueGroupIDs(fromProfiles).sorted()
    }

    /// An extension bundle lives in App.app/PlugIns/Extension.appex. Two levels up is the app.
    public static func containingAppBundleURL(from bundleURL: URL) -> URL? {
        let appURL = bundleURL.deletingLastPathComponent().deletingLastPathComponent()
        guard appURL.pathExtension == "app", appURL.standardizedFileURL != bundleURL.standardizedFileURL else {
            return nil
        }
        return appURL
    }

    public static func provisionBundles(startingFrom bundle: Bundle) -> [Bundle] {
        var bundles = [bundle]
        if let appBundle = containingAppBundle(from: bundle) {
            bundles.append(appBundle)
        }
        return bundles
    }

    public static func uniqueGroupIDs(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return ids.filter { id in
            guard !id.isEmpty, !id.contains("$"), seen.insert(id).inserted else { return false }
            return true
        }
    }

    public static func groups(inProvisionOf bundle: Bundle) -> [String] {
        guard let url = bundle.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url) else { return [] }
        return groups(inProvisionData: data)
    }

    /// Provisioning profiles are CMS blobs with a plaintext XML plist inside.
    public static func groups(inProvisionData data: Data) -> [String] {
        guard let entitlements = entitlements(inProvisionData: data),
              let groups = entitlements["com.apple.security.application-groups"] as? [String] else { return [] }
        return uniqueGroupIDs(groups)
    }

    public static func keychainAccessGroups(inProvisionData data: Data) -> [String] {
        guard let entitlements = entitlements(inProvisionData: data),
              let groups = entitlements["keychain-access-groups"] as? [String] else { return [] }
        return groups
    }

    public static func keychainAccessGroups(bundle: Bundle = .main) -> [String] {
        var groups: [String] = []
        for candidate in provisionBundles(startingFrom: bundle) {
            guard let url = candidate.url(forResource: "embedded", withExtension: "mobileprovision"),
                  let data = try? Data(contentsOf: url) else { continue }
            groups.append(contentsOf: keychainAccessGroups(inProvisionData: data))
        }
        return uniqueGroupIDs(groups)
    }

    /// `TEAMID.*` in a profile means the shared item should live at `TEAMID.flowvoice.shared`.
    public static func keychainCandidates(accessGroups: [String], teamPrefix: String?) -> [String] {
        var candidates: [String] = []
        for entry in accessGroups where entry.hasSuffix(".*") {
            let team = String(entry.dropLast(2))
            if isTeamID(team) {
                candidates.append("\(team).flowvoice.shared")
            }
        }
        if let teamPrefix, isTeamID(teamPrefix) {
            candidates.append("\(teamPrefix).flowvoice.shared")
        }
        for entry in accessGroups where !entry.hasSuffix(".*") && !entry.contains("$") {
            candidates.append(entry)
        }
        return uniqueGroupIDs(candidates)
    }

    public static func teamPrefix(inProvisionData data: Data) -> String? {
        guard let plist = propertyList(inProvisionData: data) else { return nil }
        if let prefixes = plist["ApplicationIdentifierPrefix"] as? [String],
           let prefix = prefixes.first, isTeamID(prefix) {
            return prefix
        }
        if let teams = plist["TeamIdentifier"] as? [String],
           let prefix = teams.first, isTeamID(prefix) {
            return prefix
        }
        if let entitlements = plist["Entitlements"] as? [String: Any],
           let appID = entitlements["application-identifier"] as? String,
           let dot = appID.firstIndex(of: ".") {
            let prefix = String(appID[..<dot])
            if isTeamID(prefix) { return prefix }
        }
        return nil
    }

    public static func teamPrefix(bundle: Bundle = .main) -> String? {
        for candidate in provisionBundles(startingFrom: bundle) {
            guard let url = candidate.url(forResource: "embedded", withExtension: "mobileprovision"),
                  let data = try? Data(contentsOf: url),
                  let prefix = teamPrefix(inProvisionData: data) else { continue }
            return prefix
        }
        return nil
    }

    public static func isTeamID(_ value: String) -> Bool {
        value.count == 10 && value.allSatisfy { $0.isLetter || $0.isNumber }
    }

    public static func resolvedKeychainAccessGroup(bundle: Bundle = .main) -> String? {
        keychainCandidates(
            accessGroups: keychainAccessGroups(bundle: bundle),
            teamPrefix: teamPrefix(bundle: bundle)
        ).first
    }

    public static func probe(
        id: String,
        fileManager: FileManager = .default
    ) -> Bool {
        let container: URL?
        if let groupDirectoryOverride {
            container = groupDirectoryOverride(id)
        } else {
            container = containerURL(for: id, fileManager: fileManager)
        }
        guard let container else { return false }
        guard prepare(container, fileManager: fileManager) else { return false }

        let defaults: UserDefaults?
        if let userDefaultsOverride {
            defaults = userDefaultsOverride(id)
        } else {
            defaults = UserDefaults(suiteName: id)
        }
        guard let defaults else { return false }
        let key = "flowvoice.appgroup.probe"
        defaults.set("ok", forKey: key)
        defaults.synchronize()
        return defaults.string(forKey: key) == "ok"
    }

    private static func resolve(bundle: Bundle, fileManager: FileManager) -> AppGroupResolution {
        let profileCandidates = profileGroupIDs(bundle: bundle)
        let allCandidates = candidateGroupIDs(bundle: bundle)
        let keychainGroups = keychainAccessGroups(bundle: bundle)
        let team = teamPrefix(bundle: bundle)
        let keychainGroup = keychainCandidates(accessGroups: keychainGroups, teamPrefix: team).first

        for id in allCandidates where probe(id: id, fileManager: fileManager) {
            return AppGroupResolution(
                resolvedID: id,
                profileCandidates: profileCandidates,
                allCandidates: allCandidates,
                isAvailable: true,
                keychainAccessGroups: keychainGroups,
                teamIdentifier: team,
                keychainAccessGroup: keychainGroup
            )
        }

        return AppGroupResolution(
            resolvedID: preferredGroupID,
            profileCandidates: profileCandidates,
            allCandidates: allCandidates,
            isAvailable: false,
            keychainAccessGroups: keychainGroups,
            teamIdentifier: team,
            keychainAccessGroup: keychainGroup
        )
    }

    private static func containingAppBundle(from bundle: Bundle) -> Bundle? {
        guard let appURL = containingAppBundleURL(from: bundle.bundleURL) else { return nil }
        return Bundle(url: appURL)
    }

    private static func containerURL(for id: String, fileManager: FileManager) -> URL? {
        #if canImport(Darwin)
        fileManager.containerURL(forSecurityApplicationGroupIdentifier: id)
        #else
        _ = fileManager
        _ = id
        return nil
        #endif
    }

    @discardableResult
    static func prepare(_ directory: URL, fileManager: FileManager) -> Bool {
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            let probe = directory.appendingPathComponent(".flowvoice-write-probe")
            try Data("ok".utf8).write(to: probe, options: .atomic)
            try? fileManager.removeItem(at: probe)
            return true
        } catch {
            return false
        }
    }

    private static func entitlements(inProvisionData data: Data) -> [String: Any]? {
        propertyList(inProvisionData: data)?["Entitlements"] as? [String: Any]
    }

    static func propertyList(inProvisionData data: Data) -> [String: Any]? {
        guard let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8)) else { return nil }
        let xml = data.subdata(in: start.lowerBound..<end.upperBound)
        return try? PropertyListSerialization.propertyList(from: xml, options: [], format: nil) as? [String: Any]
    }
}
