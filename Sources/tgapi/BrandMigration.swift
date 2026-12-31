import Foundation

enum TGExtraFEBrandMigration {
    private static let legacyPrefix = "TGExtra"
    private static let prefix = "TGExtraFE"
    private static let marker = "TGExtraFEPreferenceSchemaVersion"

    static func migrate(_ defaults: UserDefaults, domain: String) {
        let stored = defaults.persistentDomain(forName: domain) ?? [:]
        guard (stored[marker] as? Int ?? 0) < 1 else { return }

        for (key, value) in stored where key.hasPrefix(legacyPrefix) && !key.hasPrefix(prefix) {
            let newKey = prefix + key.dropFirst(legacyPrefix.count)
            if stored[newKey] == nil {
                defaults.set(value, forKey: newKey)
            }
        }
        defaults.set(1, forKey: marker)
    }

    fileprivate static let install: Void = {
        guard let domain = Bundle.main.bundleIdentifier else { return }
        migrate(.standard, domain: domain)
    }()
}

@_cdecl("TGExtraFEPreparePreferences")
func TGExtraFEPreparePreferences() {
    _ = TGExtraFEBrandMigration.install
}
