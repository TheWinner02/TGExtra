import Foundation
import SwiftSignalKit

@_silgen_name("TGExtraFixtureNetworkService")
func fixtureNetworkService() -> AnyObject
@_silgen_name("TGExtraFixtureNetworkRequest")
func fixtureNetworkRequest(_ data: Data, _ reply: @escaping (Data) -> Void) -> AnyObject
@_silgen_name("TGExtraFixtureAddNetworkRequest")
func fixtureAddNetworkRequest(_ service: AnyObject, _ request: AnyObject) -> Disposable
@_silgen_name("TGExtraFixtureForwardedNetworkRequests")
func fixtureForwardedNetworkRequests() -> Int
@_silgen_name("TGExtraFixtureLastNetworkPayload")
func fixtureLastNetworkPayload() -> Data

private final class IncompatibleRequest {
    let payload = Data([1])
    let parse: (Data) -> Any? = { $0 }
    let completedImpl: (Int) -> Void = { _ in fatalError("incompatible callback must never be invoked") }
}

@main struct NetworkServiceABITests {
    static func main() {
        TGExtraInstallNetworkServiceHooks()
        let status = UserDefaults.standard.string(forKey: "TGExtraNetworkCompatibilityStatus") ?? ""
        precondition(status.hasPrefix("Adattatore rete nativo attivo"), status)
        let service = fixtureNetworkService()
        var ordinary = false
        let ordinaryRequest = fixtureNetworkRequest(Data([0])) { response in
            precondition(response == Data([10])); ordinary = true
        }
        fixtureAddNetworkRequest(service, ordinaryRequest).dispose()
        precondition(ordinary && fixtureForwardedNetworkRequests() == 1)
        let delivered = DispatchSemaphore(value: 0)
        let fake = fixtureNetworkRequest(Data([1])) { response in
            precondition(response == Data("fake".utf8)); delivered.signal()
        }
        let token = fixtureAddNetworkRequest(service, fake)
        precondition(delivered.wait(timeout: .now() + 3) == .success)
        precondition(fixtureForwardedNetworkRequests() == 1, "blocked requests must never reach the engine")
        token.dispose()
        let incompatible = fixtureAddNetworkRequest(service, IncompatibleRequest())
        precondition(fixtureForwardedNetworkRequests() == 1)
        incompatible.dispose()
        var silent = false
        let silentRequest = fixtureNetworkRequest(Data([2])) { _ in silent = true }
        fixtureAddNetworkRequest(service, silentRequest).dispose()
        precondition(silent && fixtureLastNetworkPayload() == Data([3]))
        UserDefaults.standard.set(true, forKey: "disableForwardRestriction")
        var patchedResponse = false
        let responseRequest = fixtureNetworkRequest(Data([0])) { response in
            precondition(response == Data([10, 9])); patchedResponse = true
        }
        fixtureAddNetworkRequest(service, responseRequest).dispose()
        UserDefaults.standard.removeObject(forKey: "disableForwardRestriction")
        precondition(patchedResponse)
        print("New request service ABI: original dispatch, blocked request completion, incompatible callback rejection, payload and response filters passed")
    }
}
