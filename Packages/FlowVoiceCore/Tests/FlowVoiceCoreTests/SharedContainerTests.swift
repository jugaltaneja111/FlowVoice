import XCTest
@testable import FlowVoiceCore

final class SharedContainerTests: XCTestCase {
    override func tearDown() {
        SharedContainer.groupDirectoryOverride = nil
        SharedContainer.userDefaultsOverride = nil
        SharedContainer.resetCache()
        super.tearDown()
    }

    func testProvisionParsingReadsCMSWrappedPlistAndSortsGroups() {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>
        <key>ApplicationIdentifierPrefix</key><array><string>ABCDE12345</string></array>
        <key>TeamIdentifier</key><array><string>ABCDE12345</string></array>
        <key>Entitlements</key><dict>
        <key>com.apple.security.application-groups</key>
        <array>
        <string>group.ZZZZZ99999.flarestore</string>
        <string>group.com.jugaltaneja.flowvoice</string>
        <string>group.ABCDE12345.1</string>
        <string>group.$(AppIdentifierPrefix).ignored</string>
        <string></string>
        </array>
        <key>keychain-access-groups</key>
        <array><string>ABCDE12345.*</string></array>
        <key>application-identifier</key>
        <string>ABCDE12345.com.jugaltaneja.flowvoice</string>
        </dict></dict></plist>
        """
        let data = Data("CMS-PREFIX".utf8) + Data(xml.utf8) + Data("TRAILER".utf8)

        XCTAssertEqual(
            SharedContainer.groups(inProvisionData: data).sorted(),
            [
                "group.ABCDE12345.1",
                "group.ZZZZZ99999.flarestore",
                "group.com.jugaltaneja.flowvoice"
            ]
        )
        XCTAssertEqual(SharedContainer.teamPrefix(inProvisionData: data), "ABCDE12345")
        XCTAssertEqual(
            SharedContainer.keychainAccessGroups(inProvisionData: data),
            ["ABCDE12345.*"]
        )
        XCTAssertEqual(
            SharedContainer.keychainCandidates(
                accessGroups: SharedContainer.keychainAccessGroups(inProvisionData: data),
                teamPrefix: "ABCDE12345"
            ),
            ["ABCDE12345.flowvoice.shared"]
        )
        XCTAssertFalse(SharedContainer.isTeamID("short"))
        XCTAssertTrue(SharedContainer.groups(inProvisionData: Data("not-a-profile".utf8)).isEmpty)
    }

    func testCandidateGroupIDsAlwaysIncludePreferredFallback() {
        let ids = SharedContainer.candidateGroupIDs(bundle: Bundle(for: SharedContainerTests.self))
        XCTAssertTrue(ids.contains(SharedContainer.preferredGroupID))
        XCTAssertTrue(ids.allSatisfy { !$0.contains("$") })
        XCTAssertTrue(AppGroupConstants.candidateSuiteNames().contains(SharedContainer.preferredGroupID))
    }

    func testContainingAppBundleURLWalksOutOfKeyboardAppex() {
        let appex = URL(fileURLWithPath: "/tmp/FlowVoice.app/PlugIns/FlowVoiceKeyboard.appex")
        XCTAssertEqual(
            SharedContainer.containingAppBundleURL(from: appex)?.path,
            "/tmp/FlowVoice.app"
        )
        XCTAssertNil(SharedContainer.containingAppBundleURL(from: URL(fileURLWithPath: "/tmp/FlowVoice.app")))
    }

    func testProbePicksFirstWorkingSortedProfileGroup() throws {
        let first = FileManager.default.temporaryDirectory.appendingPathComponent("fv-group-a-\(UUID().uuidString)", isDirectory: true)
        let second = FileManager.default.temporaryDirectory.appendingPathComponent("fv-group-b-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: first, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: first)
            try? FileManager.default.removeItem(at: second)
        }

        let suiteA = "flowvoice.probe.a.\(UUID().uuidString)"
        let suiteB = "flowvoice.probe.b.\(UUID().uuidString)"
        let defaultsA = UserDefaults(suiteName: suiteA)!
        let defaultsB = UserDefaults(suiteName: suiteB)!
        defaultsA.removePersistentDomain(forName: suiteA)
        defaultsB.removePersistentDomain(forName: suiteB)

        SharedContainer.groupDirectoryOverride = { id in
            if id == "group.aaa.flarestore" { return first }
            if id == "group.zzz.flarestore" { return second }
            return nil
        }
        SharedContainer.userDefaultsOverride = { id in
            if id == "group.aaa.flarestore" { return defaultsA }
            if id == "group.zzz.flarestore" { return defaultsB }
            return nil
        }

        XCTAssertTrue(SharedContainer.probe(id: "group.aaa.flarestore"))
        XCTAssertTrue(SharedContainer.probe(id: "group.zzz.flarestore"))
        XCTAssertFalse(SharedContainer.probe(id: "group.missing"))

        defaultsA.removePersistentDomain(forName: suiteA)
        defaultsB.removePersistentDomain(forName: suiteB)
    }
}
