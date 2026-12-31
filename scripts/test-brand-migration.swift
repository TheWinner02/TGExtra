import Foundation

@main
enum BrandMigrationTests {
    static func main() {
        let suite = "tgextrafe-brand-migration-(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        defaults.set("it", forKey: "TGExtraLanguage")
        defaults.set(true, forKey: "TGExtraRevealSpoilers")
        defaults.set(false, forKey: "TGExtraFERevealSpoilers")
        defaults.set([["id": 13]], forKey: "TGExtraRetainedMessageRecords")
        defaults.set(true, forKey: "disableForwardRestriction")

        TGExtraFEBrandMigration.migrate(defaults, domain: suite)
        precondition(defaults.string(forKey: "TGExtraFELanguage") == "it")
        precondition(!defaults.bool(forKey: "TGExtraFERevealSpoilers"))
        precondition(defaults.array(forKey: "TGExtraFERetainedMessageRecords") != nil)
        precondition(defaults.bool(forKey: "disableForwardRestriction"))
        precondition(defaults.string(forKey: "TGExtraLanguage") == "it")
        precondition(defaults.object(forKey: "TGExtraFEFERevealSpoilers") == nil)

        defaults.removeObject(forKey: "TGExtraFERetainedMessageRecords")
        TGExtraFEBrandMigration.migrate(defaults, domain: suite)
        precondition(defaults.array(forKey: "TGExtraFERetainedMessageRecords") == nil)
        print("Preference and archive migration passed")
    }
}
