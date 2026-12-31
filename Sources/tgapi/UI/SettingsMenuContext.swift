import UIKit

@objc(TGExtraFESettingsMenuContext)
final class SettingsMenuContext: NSObject {
    @objc(isLegacySettingsController:)
    static func isLegacySettingsController(_ controller: UIViewController) -> Bool {
        nativeStoredValue(named: "isSettings", in: controller) as? Bool == true
    }
}
