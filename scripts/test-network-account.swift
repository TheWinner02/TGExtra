import Foundation

private final class Context: NSObject { @objc let serialization = NSObject() }
private final class Transport: NSObject {
    @objc let context: Context
    init(_ context: Context) { self.context = context }
}
private struct LegacyNetwork { let basePath: String; let mtProto: Transport }
private struct NewNetwork { let basePath: String; let context: Context; let mainSession = NSObject() }
private struct LegacyAccount { let network: LegacyNetwork }
private struct NewAccount { let network: NewNetwork }

@main struct NetworkAccountTests {
    static func main() {
        let a = Context(), b = Context()
        let legacy = LegacyAccount(network: LegacyNetwork(basePath: "account-a", mtProto: Transport(a)))
        let modern = NewAccount(network: NewNetwork(basePath: "account-b", context: b))
        precondition(NativeAccountNetwork.path(legacy) == "account-a")
        precondition(NativeAccountNetwork.path(modern) == "account-b")
        precondition(NativeAccountNetwork.context(legacy.network) === a)
        precondition(NativeAccountNetwork.context(modern.network) === b)
        precondition(NativeAccountNetwork.matches(a, eventSource: legacy.network.mtProto))
        precondition(NativeAccountNetwork.matches(b, eventSource: b.serialization))
        precondition(!NativeAccountNetwork.matches(a, eventSource: b.serialization))
        precondition(!NativeAccountNetwork.matches(b, eventSource: legacy.network.mtProto))
        precondition(NativeAccountNetwork.path(NewAccount(network: NewNetwork(basePath: "", context: a))) == nil)
        print("Legacy/new account identity and cross-account deletion rejection passed")
    }
}
