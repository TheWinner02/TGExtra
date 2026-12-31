import Foundation
import Postbox
import TelegramCore
import tgapiC

@main struct CopyProtectionABITests {
    static func main() {
        let preference = "disableForwardRestriction"
        UserDefaults.standard.removeObject(forKey: preference)
        defer { UserDefaults.standard.removeObject(forKey: preference) }
        precondition(TGExtraFEInstallNativeCopyProtectionHooks() == 3, "All three native checks must be hooked")
        precondition(TGExtraFEUsesNativeCopyProtection() != 0)
        let protected = FixturePeer(true)
        let ordinary = FixturePeer(false)
        let privateMessage = Message(true)
        let publicMessage = Message(false)
        let peers: [any Peer] = [protected, ordinary]
        let engines: [EnginePeer] = [
            .user(protected), .group(protected), .channel(protected), .secret(protected),
            .guest(protected), .anonymous(protected), .other(protected), .temporary(protected),
            .channel(ordinary)
        ]
        for enabled in [false, true, false, true, false] {
            UserDefaults.standard.set(enabled, forKey: preference)
            precondition(privateMessage.isCopyProtected() == !enabled)
            precondition(!publicMessage.isCopyProtected())
            precondition(peers[0].isCopyProtectionEnabled == !enabled)
            precondition(!peers[1].isCopyProtectionEnabled)
            for engine in engines.prefix(8) { precondition(engine.isCopyProtectionEnabled == !enabled) }
            precondition(!engines[8].isCopyProtectionEnabled)
        }
        // The native objects retain their original protection throughout.
        precondition(protected.protectedContent && privateMessage.protectedContent)
        precondition(!ordinary.protectedContent && !publicMessage.protectedContent)
        print("Native protection ABI: message/context, protocol metadata/witnesses, tagged enum and toggle restoration passed")
    }
}
