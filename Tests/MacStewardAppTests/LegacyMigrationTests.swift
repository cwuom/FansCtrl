import Foundation
import Testing
@testable import MacStewardApp

@Suite(.serialized) struct LegacyMigrationTests {
    private let defaults = UserDefaults.standard
    private let domain = "macsteward.tests.migration.\(UUID().uuidString)"
    private let legacy = "macsteward.tests.legacy.\(UUID().uuidString)"

    private func cleanup() {
        defaults.removePersistentDomain(forName: domain)
        defaults.removePersistentDomain(forName: legacy)
    }

    @Test func copiesLegacyPreferencesOnce() {
        defer { cleanup() }
        defaults.setPersistentDomain(["AppleLanguages": ["en"], "showWindowOnLaunch": false], forName: legacy)

        #expect(LegacyFansCtrl.migratePreferences(defaults: defaults, domain: domain, legacyDomain: legacy))
        let migrated = defaults.persistentDomain(forName: domain) ?? [:]
        #expect(migrated["AppleLanguages"] as? [String] == ["en"])
        #expect(migrated["showWindowOnLaunch"] as? Bool == false)

        // 迁移过一次后，用户在新版里改的设置不能被旧值再覆盖
        var changed = migrated
        changed["AppleLanguages"] = ["zh-Hans"]
        defaults.setPersistentDomain(changed, forName: domain)
        #expect(!LegacyFansCtrl.migratePreferences(defaults: defaults, domain: domain, legacyDomain: legacy))
        #expect(defaults.persistentDomain(forName: domain)?["AppleLanguages"] as? [String] == ["zh-Hans"])
    }

    @Test func keepsValuesAlreadySetInNewDomain() {
        defer { cleanup() }
        defaults.setPersistentDomain(["autoProbeWebServices": false, "showWindowOnLaunch": false], forName: legacy)
        defaults.setPersistentDomain(["showWindowOnLaunch": true], forName: domain)

        LegacyFansCtrl.migratePreferences(defaults: defaults, domain: domain, legacyDomain: legacy)
        let merged = defaults.persistentDomain(forName: domain) ?? [:]
        #expect(merged["showWindowOnLaunch"] as? Bool == true)
        #expect(merged["autoProbeWebServices"] as? Bool == false)
    }

    @Test func freshInstallOnlyMarksMigrated() {
        defer { cleanup() }
        #expect(!LegacyFansCtrl.migratePreferences(defaults: defaults, domain: domain, legacyDomain: legacy))
        #expect(defaults.persistentDomain(forName: domain)?[LegacyFansCtrl.migratedKey] as? Bool == true)
    }

    @Test func detectsLegacyDaemonPlist() throws {
        let path = FileManager.default.temporaryDirectory.appending(path: "legacy-\(UUID().uuidString).plist").path
        #expect(!LegacyFansCtrl.serviceInstalled(plistPath: path))
        try Data().write(to: URL(fileURLWithPath: path))
        defer { try? FileManager.default.removeItem(atPath: path) }
        #expect(LegacyFansCtrl.serviceInstalled(plistPath: path))
    }
}
