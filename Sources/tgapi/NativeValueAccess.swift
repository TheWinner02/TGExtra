import Foundation
import ObjectiveC
@_spi(Reflection) import Swift

// Runtime layout queries, rather than offsets copied from one Telegram build.
// Every write requires an exact native field type and a complete layout query.
enum NativeValueAccess {
    struct Field {
        let name: String
        let offset: Int
        let type: Any.Type
    }

    static func metadata(_ type: Any.Type) -> UnsafeRawPointer {
        unsafeBitCast(type, to: UnsafeRawPointer.self)
    }

    static func fields(_ type: Any.Type, isClass: Bool = false) -> [Field]? {
        var result: [Field] = []
        let complete = _forEachField(of: type, options: isClass ? .classType : []) { name, offset, type, _ in
            result.append(Field(name: String(cString: name), offset: offset, type: type))
            return true
        }
        guard complete else { return nil }
        return result
    }

    static func classField<T>(_ object: AnyObject, name: String, as valueType: T.Type) -> UnsafeMutablePointer<T>? {
        guard let fields = fields(Swift.type(of: object), isClass: true),
              let field = fields.first(where: { $0.name == name }),
              field.type == T.self, field.offset >= 16 else { return nil }
        return Unmanaged.passUnretained(object).toOpaque()
            .advanced(by: field.offset).assumingMemoryBound(to: T.self)
    }

    // These two native attributes have only scalar fields and their initializers
    // only assign those fields. Newer clients internalize the initializer
    // symbols. Allocate using the native class metadata after validating *all*
    // fields, the superclass, size and alignment. Never use this for arbitrary
    // Telegram classes or objects containing reference/weak/unowned fields.
    static func scalarObject(_ type: AnyClass, expected: [(String, Any.Type)],
                             initialize: (UnsafeMutableRawPointer, [Field]) -> Void) -> AnyObject? {
        guard TGExtraCanUseOpaqueSwiftABI() else { return nil }
        let superclass = class_getSuperclass(type).map(NSStringFromClass)
        guard superclass == nil || superclass == "SwiftObject" || superclass == "Swift._SwiftObject" || superclass == "_TtCs12_SwiftObject" else { return nil }
        guard
              let fields = fields(type, isClass: true), fields.count == expected.count,
              zip(fields, expected).allSatisfy({ $0.0.name == $0.1.0 && $0.0.type == $0.1.1 }) else { return nil }
        let meta = metadata(type)
        // Stable 64-bit Swift ClassMetadata header (Objective-C interop).
        let size = Int(meta.load(fromByteOffset: 48, as: UInt32.self))
        let alignment = Int(meta.load(fromByteOffset: 52, as: UInt16.self))
        guard size >= 16, size <= 64, alignment == 7,
              fields.allSatisfy({ field in
                  let witnesses = metadata(field.type).load(fromByteOffset: -8, as: UnsafeRawPointer.self)
                  let fieldSize = witnesses.load(fromByteOffset: 64, as: Int.self)
                  let flags = witnesses.load(fromByteOffset: 80, as: UInt32.self)
                  return flags & 0x00410000 == 0 && fieldSize > 0 && fieldSize <= 16 &&
                      field.offset >= 16 && field.offset <= size - fieldSize
              }) else { return nil }
        let object = nativeAllocateObject(type, size, alignment)
        initialize(Unmanaged.passUnretained(object).toOpaque(), fields)
        return object
    }

    // Mirror gives the native tuple metadata for an enum's associated values.
    // Project a private copy using its own value witnesses, replace just the
    // typed field, and restore the original case tag. Other associated values
    // (reply, thread, grouping, rich text, correlation IDs) remain untouched.
    static func replacingEnumField<E, T>(_ value: E, name: String, with replacement: T) -> E? {
        guard TGExtraCanUseOpaqueSwiftABI() else { return nil }
        let mirror = Mirror(reflecting: value)
        guard mirror.displayStyle == .enum,
              let payload = mirror.children.first?.value,
              Mirror(reflecting: payload).displayStyle == .tuple else { return nil }
        let tuple = metadata(Swift.type(of: payload))
        guard tuple.load(as: UInt.self) == 0x301 else { return nil }
        let count = tuple.load(fromByteOffset: 8, as: Int.self)
        guard count > 0, count <= 32,
              let labels = tuple.load(fromByteOffset: 16, as: UnsafePointer<CChar>?.self) else { return nil }
        let names = String(cString: labels).split(separator: " ", omittingEmptySubsequences: false)
        guard let index = names.prefix(count).firstIndex(of: Substring(name)) else { return nil }
        let fieldType = tuple.load(fromByteOffset: 24 + index * 16, as: UnsafeRawPointer.self)
        let offset = tuple.load(fromByteOffset: 32 + index * 16, as: Int.self)
        guard fieldType == metadata(T.self), offset >= 0,
              offset + MemoryLayout<T>.size <= MemoryLayout<E>.size else { return nil }
        let meta = metadata(E.self)
        let witnesses = meta.load(fromByteOffset: -8, as: UnsafeRawPointer.self)
        let flags = witnesses.load(fromByteOffset: 80, as: UInt32.self)
        guard flags & 0x00200000 != 0, flags & 0x00400000 == 0 else { return nil }
        typealias Tag = @convention(thin) (UnsafeRawPointer, UnsafeRawPointer) -> UInt32
        typealias Project = @convention(thin) (UnsafeMutableRawPointer, UnsafeRawPointer) -> Void
        typealias Inject = @convention(thin) (UnsafeMutableRawPointer, UInt32, UnsafeRawPointer) -> Void
        let tag = unsafeBitCast(witnesses.load(fromByteOffset: 88, as: UnsafeRawPointer.self), to: Tag.self)
        let project = unsafeBitCast(witnesses.load(fromByteOffset: 96, as: UnsafeRawPointer.self), to: Project.self)
        let inject = unsafeBitCast(witnesses.load(fromByteOffset: 104, as: UnsafeRawPointer.self), to: Inject.self)
        var copy = value
        withUnsafeMutablePointer(to: &copy) { pointer in
            let raw = UnsafeMutableRawPointer(pointer)
            let caseTag = tag(UnsafeRawPointer(raw), meta)
            project(raw, meta)
            raw.advanced(by: offset).assumingMemoryBound(to: T.self).pointee = replacement
            inject(raw, caseTag, meta)
        }
        return copy
    }
}

@_silgen_name("swift_allocObject")
private func nativeAllocateObject(_ type: Any.Type, _ size: Int, _ alignmentMask: Int) -> AnyObject

@_silgen_name("TGExtraCanUseOpaqueSwiftABI")
func TGExtraCanUseOpaqueSwiftABI() -> Bool
