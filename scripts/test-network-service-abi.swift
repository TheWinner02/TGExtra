import Foundation
import Darwin
import SwiftSignalKit
import tgapiC

@_silgen_name("TGExtraFEFixtureSetNativeCopyProtection")
func fixtureSetNativeCopyProtection(_ active: Int32)

@_silgen_name("TGExtraFEFixtureNetworkService")
func fixtureNetworkService() -> AnyObject
@_silgen_name("TGExtraFEFixtureNetworkRequest")
func fixtureNetworkRequest(_ data: Data, _ reply: @escaping (Data) -> Void) -> AnyObject
@_silgen_name("TGExtraFEFixtureAddNetworkRequest")
func fixtureAddNetworkRequest(_ service: AnyObject, _ request: AnyObject) -> Disposable
@_silgen_name("TGExtraFEFixtureForwardedNetworkRequests")
func fixtureForwardedNetworkRequests() -> Int
@_silgen_name("TGExtraFEFixtureLastNetworkPayload")
func fixtureLastNetworkPayload() -> Data
@_silgen_name("TGExtraFEFixturePolicyVisits")
func fixturePolicyVisits() -> UInt
@_silgen_name("TGExtraFEFixtureBlockedDecisions")
func fixtureBlockedDecisions() -> UInt
@_silgen_name("TGExtraFEFixtureNativeCompletions")
func fixtureNativeCompletions() -> Int
@_silgen_name("TGExtraFEFixtureAllowsLocalCompletion")
func fixtureAllowsLocalCompletion() -> Bool

private final class IncompatibleRequest {
    let payload = Data([1])
    let parse: (Data) -> Any? = { $0 }
    let completedImpl: (Int) -> Void = { _ in fatalError("incompatible callback must never be invoked") }
}

private func activeServiceWitnessImage(_ service: AnyObject) -> String {
    typealias Lookup = @convention(thin) (UnsafeRawPointer, UnsafeRawPointer) -> UnsafeRawPointer?
    guard let handle = dlopen(nil, RTLD_NOW) else { return "process handle unavailable" }
    defer { dlclose(handle) }
    guard let descriptor = dlsym(handle, "$s12TelegramCore27NetworkEngineRequestServiceMp"),
          let lookup = NativeValueAccess.runtimeFunction("swift_conformsToProtocol", as: Lookup.self),
          let table = lookup(NativeValueAccess.metadata(Swift.type(of: service)), UnsafeRawPointer(descriptor)) else { return "native conformance unavailable" }
    let method = table.load(fromByteOffset: 8, as: UnsafeRawPointer.self)
    var info = Dl_info()
    guard dladdr(method, &info) != 0, let path = info.dli_fname else { return "method image unavailable" }
    return URL(fileURLWithPath: String(cString: path)).lastPathComponent
}

@main struct NetworkServiceABITests {
    static func main() {
        UserDefaults.standard.removeObject(forKey: "disableForwardRestriction")
        defer { UserDefaults.standard.removeObject(forKey: "disableForwardRestriction") }
        TGExtraFEInstallNetworkServiceHooks()
        let status = UserDefaults.standard.string(forKey: "TGExtraFENetworkCompatibilityStatus") ?? ""
        precondition(status.hasPrefix("Adattatore rete nativo attivo"), status)
        let expectedFake = Data("fake".utf8)
        precondition(TGExtraFENetworkPolicy.fakeResponse(Data([1])) == expectedFake,
            "The Objective-C policy fixture must independently produce the expected local response")
        let baselineVisits = fixturePolicyVisits()
        let baselineBlocks = fixtureBlockedDecisions()
        func diagnostics() -> String {
            let state = UserDefaults.standard.string(forKey: "TGExtraFENetworkCompatibilityStatus") ?? "none"
            return "engine requests=\(fixtureForwardedNetworkRequests()); policy visits=\(fixturePolicyVisits() - baselineVisits); fake decisions=\(fixtureBlockedDecisions() - baselineBlocks); status=\(state)"
        }
        let service = fixtureNetworkService()
        print("Active service witness image: \(activeServiceWitnessImage(service))")
        var ordinary = false
        let ordinaryRequest = fixtureNetworkRequest(Data([0])) { response in
            precondition(response == Data([10])); ordinary = true
        }
        fixtureAddNetworkRequest(service, ordinaryRequest).dispose()
        precondition(ordinary && fixtureForwardedNetworkRequests() == 1, diagnostics())
        print("Ordinary request diagnostics: \(diagnostics())")
        let delivered = DispatchSemaphore(value: 0)
        let fake = fixtureNetworkRequest(Data([1])) { response in
            precondition(response == expectedFake,
                "Expected local response \(Array(expectedFake)); received \(Array(response)); \(diagnostics())")
            delivered.signal()
        }
        let token = fixtureAddNetworkRequest(service, fake)
        if fixtureAllowsLocalCompletion() {
            precondition(delivered.wait(timeout: .now() + 3) == .success,
                "Local response timed out: \(diagnostics())")
            precondition(fixtureNativeCompletions() == 1, "The native completed method must deliver the response exactly once")
        } else {
            precondition(delivered.wait(timeout: .now() + 0.1) == .timedOut,
                "Unknown response layouts must never receive a fabricated native Result")
            precondition(fixtureNativeCompletions() == 0)
            precondition(UserDefaults.standard.string(forKey: "TGExtraFENetworkCompatibilityStatus") ==
                "Richiesta privacy bloccata: ABI risposta non compatibile", diagnostics())
        }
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
        precondition(patchedResponse)
        fixtureSetNativeCopyProtection(1)
        var unmodifiedResponse = false
        let nativeRequest = fixtureNetworkRequest(Data([0])) { response in
            precondition(response == Data([10]))
            unmodifiedResponse = true
        }
        fixtureAddNetworkRequest(service, nativeRequest).dispose()
        precondition(unmodifiedResponse)
        fixtureSetNativeCopyProtection(0)
        UserDefaults.standard.removeObject(forKey: "disableForwardRestriction")
        print("New request service ABI: original dispatch, local completion/rejection (supported: \(fixtureAllowsLocalCompletion())), incompatible callback rejection, payload and response filters passed")
    }
}
