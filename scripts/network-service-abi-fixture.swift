import Foundation
import SwiftSignalKit

public final class MTRpcError: NSObject {}
public struct NetworkEngineResponseInfo {
    let timestamp: Double
    let networkType: Int32
    let duration: Double
}
public struct NetworkEngineResponse {
    let result: Any
    let info: NetworkEngineResponseInfo
}
public struct NetworkEngineRequestFailure: Error {
    let error: MTRpcError
    let info: NetworkEngineResponseInfo
}
public final class NetworkEngineRequest {
    let payload: Data
    let parse: (Data) -> Any?
    let completedImpl: (Result<NetworkEngineResponse, NetworkEngineRequestFailure>) -> Void
    init(_ payload: Data, _ reply: @escaping (Data) -> Void) {
        self.payload = payload
        let allowed = ParserState()
        self.parse = { data in
            precondition(allowed.values.contains(data),
                "Fixture parser received corrupted bytes: \(Array(data))")
            return data
        }
        self.completedImpl = { result in
            if case let .success(response) = result { reply(response.result as! Data) }
            else { fatalError("unexpected failure") }
        }
    }
    public func completed(_ result: Result<NetworkEngineResponse, NetworkEngineRequestFailure>) {
        nativeCompletions += 1
        self.completedImpl(result)
    }
}
private final class ParserState {
    let values = [Data([10]), Data([10, 9]), Data("fake".utf8)]
}
public protocol NetworkEngineRequestService: AnyObject {
    func add(_ request: NetworkEngineRequest) -> Disposable
}
private var forwarded = 0
private var lastPayload = Data()
private var nativeCompletions = 0
private final class Token: Disposable { func dispose() {} }
private final class Service: NetworkEngineRequestService {
    func add(_ request: NetworkEngineRequest) -> Disposable {
        forwarded += 1
        lastPayload = request.payload
        let value = request.parse(Data([10]))!
        request.completedImpl(.success(NetworkEngineResponse(result: value,
            info: NetworkEngineResponseInfo(timestamp: 1, networkType: 0, duration: 0))))
        return Token()
    }
}
private final class ForwardingService: NetworkEngineRequestService {
    let target: any NetworkEngineRequestService = Service()
    func add(_ request: NetworkEngineRequest) -> Disposable { target.add(request) }
}
@_silgen_name("TGExtraFixtureNetworkService")
public func fixtureNetworkService() -> AnyObject { ForwardingService() }
@_silgen_name("TGExtraFixtureNetworkRequest")
public func fixtureNetworkRequest(_ data: Data, _ reply: @escaping (Data) -> Void) -> AnyObject {
    NetworkEngineRequest(data, reply)
}
@_silgen_name("TGExtraFixtureAddNetworkRequest")
public func fixtureAddNetworkRequest(_ service: AnyObject, _ request: NetworkEngineRequest) -> Disposable {
    (service as! NetworkEngineRequestService).add(request)
}
@_silgen_name("TGExtraFixtureForwardedNetworkRequests")
public func fixtureForwardedNetworkRequests() -> Int { forwarded }
@_silgen_name("TGExtraFixtureLastNetworkPayload")
public func fixtureLastNetworkPayload() -> Data { lastPayload }
@_silgen_name("TGExtraFixtureNativeCompletions")
public func fixtureNativeCompletions() -> Int { nativeCompletions }
