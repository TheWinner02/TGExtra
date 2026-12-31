import Foundation

@_cdecl("TGExtraFECanUseOpaqueSwiftABI")
func fixtureOpaqueABI() -> Bool { true }

private final class ScalarFixture {
    let scheduleTime: Int32
    let repeatPeriod: Int32?
    init() { fatalError("The layout adapter must not call this initializer") }
}
private final class ReferenceFixture { let text = "must not allocate" }
private final class WeakFixture { weak var object: NSObject? }
private enum OutgoingFixture {
    case message(text: String, attributes: [NSObject], media: NSObject, thread: Int64, correlation: Int64?)
    case forward(source: Int64, attributes: [NSObject], options: String)
    case unsupported(Int)
}

@main struct NativeValueAccessTests {
    static func main() {
        let media = NSObject(), old = NSObject(), new = NSObject()
        let value = OutgoingFixture.message(text: "keep text", attributes: [old], media: media, thread: 99, correlation: 123)
        for _ in 0..<1000 {
            guard let changed = NativeValueAccess.replacingEnumField(value, name: "attributes", with: [new]),
                  case let .message(text, attributes, retained, thread, correlation) = changed else { fatalError("message case damaged") }
            precondition(text == "keep text" && attributes.count == 1 && attributes[0] === new)
            precondition(retained === media && thread == 99 && correlation == 123)
        }
        guard case let .message(_, attributes, _, _, _) = value else { fatalError() }
        precondition(attributes[0] === old, "original enum must remain untouched")
        let forward = OutgoingFixture.forward(source: 77, attributes: [], options: "keep options")
        guard let updated = NativeValueAccess.replacingEnumField(forward, name: "attributes", with: [new]),
              case let .forward(source, attributes, options) = updated else { fatalError("forward case damaged") }
        precondition(source == 77 && attributes[0] === new && options == "keep options")
        precondition(NativeValueAccess.replacingEnumField(value, name: "attributes", with: "wrong type") == nil)
        precondition(NativeValueAccess.replacingEnumField(value, name: "missing", with: [new]) == nil)
        precondition(NativeValueAccess.replacingEnumField(OutgoingFixture.unsupported(1), name: "attributes", with: [new]) == nil)
        let object = NativeValueAccess.scalarObject(ScalarFixture.self,
            expected: [("scheduleTime", Int32.self), ("repeatPeriod", Int32?.self)]) { raw, fields in
            raw.advanced(by: fields[0].offset).assumingMemoryBound(to: Int32.self).initialize(to: 321)
            raw.advanced(by: fields[1].offset).assumingMemoryBound(to: Int32?.self).initialize(to: nil)
        } as? ScalarFixture
        precondition(object?.scheduleTime == 321 && object?.repeatPeriod == nil)
        precondition(NativeValueAccess.scalarObject(ReferenceFixture.self, expected: [("text", Int32.self)]) { _, _ in fatalError() } == nil)
        precondition(NativeValueAccess.scalarObject(ReferenceFixture.self, expected: [("text", String.self)]) { _, _ in fatalError() } == nil)
        precondition(NativeValueAccess.fields(Int32.self, isClass: true) == nil)
        precondition(NativeValueAccess.classField(WeakFixture(), name: "object", as: NSObject?.self) == nil)
        typealias NoArgumentFunction = @convention(thin) () -> Void
        precondition(NativeValueAccess.runtimeFunction("TGExtraFEMissingRuntimeFunctionFixture", as: NoArgumentFunction.self) == nil)
        print("Native value access: enum ownership/case preservation, scalar allocation and unknown-layout rejection passed")
    }
}
