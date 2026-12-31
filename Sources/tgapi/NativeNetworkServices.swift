import Foundation
import Darwin
import ObjectiveC
import SwiftSignalKit
import tgapiC

// ABI adapter for the new class-bound, single-method request service. Using a
// locally compiled witness thunk keeps Swift's self/return conventions intact;
// no C function pretending to be a Swift method and no resilient dispatch stub.
// Export the conformance: release optimization must retain its witness method,
// which is reached through the native table rather than a visible Swift call.
public protocol NetworkServiceABI: AnyObject {
    func add(_ request: AnyObject) -> Disposable
}
private struct NetworkServiceValue {
    let object: AnyObject
    let witnesses: UnsafeRawPointer
}

private let serviceLock = NSLock()
private var originalServices: [UInt: UnsafeRawPointer] = [:]
private var serviceProtocol: UnsafeRawPointer?
private var preparedRequestKey: UInt8 = 0

private typealias ServiceConformance = @convention(thin) (UnsafeRawPointer, UnsafeRawPointer) -> UnsafeRawPointer?
private let nativeServiceConformance = NativeValueAccess.runtimeFunction("swift_conformsToProtocol", as: ServiceConformance.self)

@_cdecl("TGExtraFERememberNetworkService")
private func rememberNetworkService(_ table: UnsafeRawPointer, _ original: UnsafeRawPointer) {
    serviceLock.lock()
    originalServices[UInt(bitPattern: table)] = original
    serviceLock.unlock()
}

@inline(never)
private func originalService(_ object: AnyObject) -> (any NetworkServiceABI)? {
    guard let descriptor = serviceProtocol, let nativeServiceConformance,
          let table = nativeServiceConformance(NativeValueAccess.metadata(Swift.type(of: object)), descriptor) else { return nil }
    serviceLock.lock()
    let original = originalServices[UInt(bitPattern: table)]
    serviceLock.unlock()
    guard let original else { return nil }
    return unsafeBitCast(NetworkServiceValue(object: object, witnesses: original), to: (any NetworkServiceABI).self)
}

private final class FilteredRequest: Disposable {
    private let lock = NSRecursiveLock()
    private var finished = false
    func dispose() { lock.lock(); finished = true; lock.unlock() }
    func complete(_ action: () -> Void) {
        lock.lock()
        defer { lock.unlock() }
        guard !finished else { return }
        finished = true
        action()
    }
}

// The callback's native structs are not exported in every client. These local
// carrier types are used only after checking the native metadata field-by-field
// and checking the complete Result layout and enum tag. They never escape into
// Postbox, get reflected as native types, or get used as native Swift.Errors.
private struct EngineInfoABI {
    var timestamp: Double
    var networkType: Int32
    var duration: Double
}
private struct EngineResponseABI {
    var result: Any
    var info: EngineInfoABI
}
private struct EngineFailureABI: Error {
    var error: AnyObject
    var info: EngineInfoABI
}
private typealias EngineResultABI = Result<EngineResponseABI, EngineFailureABI>
private struct ExtendedEngineInfoABI {
    var timestamp: Double
    var networkType: Int32
    var duration: Double
    var transmissions: Int
    var answeredMessageId: Int64
    var chainedToMessageId: Int64
}
private struct ExtendedEngineResponseABI {
    var result: Any
    var info: ExtendedEngineInfoABI
}
private struct ExtendedEngineFailureABI: Error {
    var error: AnyObject
    var info: ExtendedEngineInfoABI
}
private typealias ExtendedEngineResultABI = Result<ExtendedEngineResponseABI, ExtendedEngineFailureABI>
private typealias EngineParser = (Data) -> Any?

private func parseEngineResponse(_ data: Data, parser: UnsafeRawPointer) -> Any? {
    guard MemoryLayout<Data>.size == 16, MemoryLayout<Any?>.size == 32 else { return nil }
    let result = UnsafeMutablePointer<Any?>.allocate(capacity: 1)
    defer { result.deallocate() }
    var input = data
    let invoked = withUnsafePointer(to: &input) {
        TGExtraFEParseNetworkResponse(parser, UnsafeRawPointer($0), UnsafeMutableRawPointer(result))
    }
    guard invoked != 0 else { return nil }
    return result.move()
}

private struct ParserWords {
    var function: UnsafeRawPointer
    var context: UnsafeRawPointer?
}

// Store the original closure's raw words and retain its heap context. Loading
// or assigning it as a generic Swift function would insert a reabstraction
// thunk whose indirect Data parameter differs from the native field's ABI.
private final class ResponseFilterContext {
    let original: ParserWords
    let payload: Data

    init(original: ParserWords, payload: Data) {
        self.original = original
        self.payload = payload
        TGExtraFERetainSwiftParserContext(original.context)
    }

    deinit {
        TGExtraFEReleaseSwiftParserContext(original.context)
    }
}

@_cdecl("TGExtraFEApplyNetworkResponseFilter")
public func applyNetworkResponseFilter(_ context: UnsafeRawPointer, _ data: UnsafeRawPointer,
                                        _ output: UnsafeMutableRawPointer) {
    let filter = Unmanaged<ResponseFilterContext>.fromOpaque(context).takeUnretainedValue()
    let input = data.load(as: Data.self)
    let response = TGExtraFENetworkPolicy.prepareResponse(input, payload: filter.payload)
    var original = filter.original
    let value = withUnsafePointer(to: &original) { parseEngineResponse(response, parser: UnsafeRawPointer($0)) }
    output.assumingMemoryBound(to: Any?.self).initialize(to: value)
}

private func installResponseFilter(_ request: AnyObject, payload: Data) -> Bool {
    guard let field = NativeValueAccess.classField(request, name: "parse", as: EngineParser.self),
          MemoryLayout<ParserWords>.size == MemoryLayout<EngineParser>.size else { return false }
    let storage = UnsafeMutableRawPointer(field)
    let original = storage.load(as: ParserWords.self)
    let filter = ResponseFilterContext(original: original, payload: payload)
    // Transfer one owned reference to the native thick closure. Its native
    // destroy operation releases this context just as it did the old one.
    let replacement = ParserWords(function: TGExtraFENetworkParserThunk(),
        context: UnsafeRawPointer(Unmanaged.passRetained(filter).toOpaque()))
    storage.storeBytes(of: replacement, as: ParserWords.self)
    TGExtraFEReleaseSwiftParserContext(original.context)
    return true
}

private enum EngineCompletion {
    private enum Layout: Equatable {
        case legacy, extended, unsupported
    }
    private static let lock = NSLock()
    private static var validTypes: [ObjectIdentifier: Layout] = [:]

    private static func isRPCError(_ type: Any.Type) -> Bool {
        let name = String(reflecting: type)
        return name == "MTRpcError" || name.hasSuffix(".MTRpcError")
    }

    private static func infoMatches(_ type: Any.Type, carrier: Any.Type) -> Bool {
        guard let fields = NativeValueAccess.fields(type),
              let local = NativeValueAccess.fields(carrier), fields.count == local.count else { return false }
        return zip(fields, local).allSatisfy {
            $0.0.name == $0.1.name && $0.0.offset == $0.1.offset &&
                $0.0.type == $0.1.type && $0.0.isStrong == $0.1.isStrong
        }
    }

    private static func carrierMatches(response: Any.Type, failure: Any.Type, info: Any.Type) -> Bool {
        guard let localResponse = NativeValueAccess.fields(response),
              localResponse.count == 2, localResponse[0].name == "result", localResponse[0].offset == 0,
              localResponse[0].type == Any.self,
              localResponse[1].name == "info", localResponse[1].offset == 32, localResponse[1].type == info,
              let localFailure = NativeValueAccess.fields(failure), localFailure.count == 2,
              localFailure[0].name == "error", localFailure[0].offset == 0, localFailure[0].type == AnyObject.self,
              localFailure[1].name == "info", localFailure[1].offset == 8, localFailure[1].type == info else { return false }
        return true
    }

    private static func resultMatches<R>(_ result: UnsafeRawPointer, probe: inout R) -> Bool {
        let native = result.load(fromByteOffset: -8, as: UnsafeRawPointer.self)
        let local = NativeValueAccess.metadata(R.self).load(fromByteOffset: -8, as: UnsafeRawPointer.self)
        guard native.load(fromByteOffset: 64, as: UInt.self) == local.load(fromByteOffset: 64, as: UInt.self),
              native.load(fromByteOffset: 72, as: UInt.self) == local.load(fromByteOffset: 72, as: UInt.self),
              native.load(fromByteOffset: 80, as: UInt32.self) == local.load(fromByteOffset: 80, as: UInt32.self),
              native.load(fromByteOffset: 84, as: UInt32.self) == local.load(fromByteOffset: 84, as: UInt32.self) else { return false }
        typealias Tag = @convention(thin) (UnsafeRawPointer, UnsafeRawPointer) -> UInt32
        let tag = unsafeBitCast(native.load(fromByteOffset: 88, as: UnsafeRawPointer.self), to: Tag.self)
        return withUnsafePointer(to: &probe) { tag(UnsafeRawPointer($0), result) == 0 }
    }

    private static func compatible(_ type: Any.Type) -> Layout {
        let function = NativeValueAccess.metadata(type)
        guard function.load(as: UInt.self) == 0x302 else { return .unsupported }
        let functionFlags = function.load(fromByteOffset: 8, as: UInt.self)
        // One ordinary Swift parameter; no throws, async, global actor,
        // differentiability or per-parameter ownership/inout convention.
        guard functionFlags & 0xffff == 1, functionFlags & 0x3bff0000 == 0,
              function.load(fromByteOffset: 16, as: UnsafeRawPointer.self) == NativeValueAccess.metadata(Void.self) else { return .unsupported }
        let result = function.load(fromByteOffset: 24, as: UnsafeRawPointer.self)
        guard result.load(as: UInt.self) == 0x201,
              String(reflecting: unsafeBitCast(result, to: Any.Type.self)).hasPrefix("Swift.Result<") else { return .unsupported }
        let success = result.load(fromByteOffset: 16, as: Any.Type.self)
        let failure = result.load(fromByteOffset: 24, as: Any.Type.self)
        guard String(reflecting: success) == "TelegramCore.NetworkEngineResponse",
              String(reflecting: failure) == "TelegramCore.NetworkEngineRequestFailure",
              let good = NativeValueAccess.fields(success), good.count == 2,
              good[0].name == "result", good[0].offset == 0, good[0].type == Any.self,
              good[1].name == "info", good[1].offset == 32,
              let bad = NativeValueAccess.fields(failure), bad.count == 2,
              bad[0].name == "error", bad[0].offset == 0,
              isRPCError(bad[0].type),
              bad[1].name == "info", bad[1].offset == 8, bad[1].type == good[1].type else { return .unsupported }
        // Check every primitive field and the complete Result witnesses before
        // selecting a carrier. Equal sizes or the client version alone are not
        // enough: a reordered field or a same-sized different type is rejected.
        if infoMatches(good[1].type, carrier: EngineInfoABI.self),
           carrierMatches(response: EngineResponseABI.self, failure: EngineFailureABI.self, info: EngineInfoABI.self) {
            var probe: EngineResultABI = .success(EngineResponseABI(result: true,
                info: EngineInfoABI(timestamp: 0, networkType: 0, duration: 0)))
            if resultMatches(result, probe: &probe) { return .legacy }
        }
        if infoMatches(good[1].type, carrier: ExtendedEngineInfoABI.self),
           carrierMatches(response: ExtendedEngineResponseABI.self, failure: ExtendedEngineFailureABI.self, info: ExtendedEngineInfoABI.self) {
            var probe: ExtendedEngineResultABI = .success(ExtendedEngineResponseABI(result: true,
                info: extendedInfo(timestamp: 0)))
            if resultMatches(result, probe: &probe) { return .extended }
        }
        return .unsupported
    }

    private static func layout(_ request: AnyObject) -> Layout {
        guard let fields = NativeValueAccess.fields(Swift.type(of: request), isClass: true),
              let field = fields.first(where: { $0.name == "completedImpl" }), field.offset >= 16 else { return .unsupported }
        let key = ObjectIdentifier(field.type)
        lock.lock()
        let cached = validTypes[key]
        lock.unlock()
        let valid = cached ?? compatible(field.type)
        if cached == nil { lock.lock(); validTypes[key] = valid; lock.unlock() }
        return valid
    }

    static func accepts(_ request: AnyObject) -> Bool { layout(request) != .unsupported }

    private static func extendedInfo(timestamp: Double) -> ExtendedEngineInfoABI {
        // These are local responses: no transmissions and no MTProto message
        // IDs were created. Never reuse IDs from an unrelated network request.
        ExtendedEngineInfoABI(timestamp: timestamp, networkType: 0, duration: 0,
            transmissions: 0, answeredMessageId: 0, chainedToMessageId: 0)
    }

    static func deliver(_ value: Any, to request: AnyObject) -> Bool {
        switch layout(request) {
        case .legacy:
            var result: EngineResultABI = .success(EngineResponseABI(result: value,
                info: EngineInfoABI(timestamp: Date().timeIntervalSince1970, networkType: 0, duration: 0)))
            return withUnsafePointer(to: &result) { pointer in
                TGExtraFECompleteNetworkRequest(Unmanaged.passUnretained(request).toOpaque(), UnsafeRawPointer(pointer)) != 0
            }
        case .extended:
            var result: ExtendedEngineResultABI = .success(ExtendedEngineResponseABI(result: value,
                info: extendedInfo(timestamp: Date().timeIntervalSince1970)))
            return withUnsafePointer(to: &result) { pointer in
                TGExtraFECompleteNetworkRequest(Unmanaged.passUnretained(request).toOpaque(), UnsafeRawPointer(pointer)) != 0
            }
        case .unsupported:
            return false
        }
    }
}

public final class NetworkServiceHook: NetworkServiceABI {
    @inline(never)
    public func add(_ request: AnyObject) -> Disposable {
        // The native witness passes its original service as self. Do not access
        // properties of NetworkServiceHook here: self is deliberately opaque.
        guard let original = originalService(self),
              let payload = nativeStoredValue(named: "payload", in: request) as? Data else {
            UserDefaults.standard.set("Servizio rete non riconosciuto: richiesta sospesa", forKey: "TGExtraFENetworkCompatibilityStatus")
            return FilteredRequest()
        }
        if let fake = TGExtraFENetworkPolicy.fakeResponse(payload) {
            let token = FilteredRequest()
            guard NativeValueAccess.classField(request, name: "parse", as: EngineParser.self) != nil,
                  EngineCompletion.accepts(request) else {
                // Fail closed for protected requests; never leak a read/online
                // status merely because a future build changed its callback ABI.
                UserDefaults.standard.set("Richiesta privacy bloccata: ABI risposta non compatibile", forKey: "TGExtraFENetworkCompatibilityStatus")
                return token
            }
            DispatchQueue.global().async {
                token.complete {
                    let decoded = withExtendedLifetime(request) {
                        guard let parser = NativeValueAccess.classField(request, name: "parse", as: EngineParser.self) else { return nil as Any? }
                        return parseEngineResponse(fake, parser: UnsafeRawPointer(parser))
                    }
                    guard let decoded else {
                        UserDefaults.standard.set("Richiesta privacy bloccata: risposta locale non riconosciuta", forKey: "TGExtraFENetworkCompatibilityStatus")
                        return
                    }
                    if !EngineCompletion.deliver(decoded, to: request) {
                        UserDefaults.standard.set("Richiesta privacy bloccata: metodo nativo completed non disponibile", forKey: "TGExtraFENetworkCompatibilityStatus")
                    }
                }
            }
            return token
        }
        // Switching/recording services can forward the same request through
        // another hooked service. Apply the payload/parser transformation once.
        if objc_getAssociatedObject(request, &preparedRequestKey) != nil {
            return original.add(request)
        }
        let effective = TGExtraFENetworkPolicy.preparePayload(payload)
        if effective != payload {
            guard let field = NativeValueAccess.classField(request, name: "payload", as: Data.self) else {
                UserDefaults.standard.set("Invio sospeso: payload silenzioso non applicabile", forKey: "TGExtraFENetworkCompatibilityStatus")
                return FilteredRequest()
            }
            field.pointee = effective
        }
        if UserDefaults.standard.bool(forKey: "disableForwardRestriction"),
           TGExtraFEUsesNativeCopyProtection() == 0,
           !installResponseFilter(request, payload: effective) {
            UserDefaults.standard.set("Filtro risposta non applicabile: richiesta sospesa", forKey: "TGExtraFENetworkCompatibilityStatus")
            return FilteredRequest()
        }
        objc_setAssociatedObject(request, &preparedRequestKey, NSNumber(value: true), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return original.add(request)
    }
}

@_cdecl("TGExtraFEInstallNetworkServiceHooks")
public func TGExtraFEInstallNetworkServiceHooks() {
    guard serviceProtocol == nil, let handle = dlopen(nil, RTLD_NOW) else { return }
    defer { dlclose(handle) }
    guard let descriptor = dlsym(handle, "$s12TelegramCore27NetworkEngineRequestServiceMp") else {
        UserDefaults.standard.removeObject(forKey: "TGExtraFENetworkCompatibilityStatus")
        return
    }
    guard TGExtraFECanUseOpaqueSwiftABI() else {
        UserDefaults.standard.set("Nuova rete: adattatore ABI arm64e non disponibile", forKey: "TGExtraFENetworkCompatibilityStatus")
        return
    }
    guard MemoryLayout<any NetworkServiceABI>.size == MemoryLayout<NetworkServiceValue>.size else { return }
    let example: any NetworkServiceABI = NetworkServiceHook()
    let value = unsafeBitCast(example, to: NetworkServiceValue.self)
    let method = value.witnesses.load(fromByteOffset: 8, as: UnsafeRawPointer.self)
    serviceProtocol = UnsafeRawPointer(descriptor)
    let count = TGExtraFEHookNetworkServices(method, rememberNetworkService)
    let status = count > 0 ? "Adattatore rete nativo attivo (\(count) servizi)" :
        "Nuova rete rilevata: nessun servizio agganciabile in sicurezza"
    UserDefaults.standard.set(status, forKey: "TGExtraFENetworkCompatibilityStatus")
    NSLog("[TGExtraFE Network] %@", status)
}
