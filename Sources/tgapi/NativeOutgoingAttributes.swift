import Foundation
import Postbox
import TelegramCore

enum NativeOutgoingAttributes {
    static func attributes(_ message: EnqueueMessage) -> [MessageAttribute]? {
        guard let payload = Mirror(reflecting: message).children.first?.value else { return nil }
        return nativeStoredValue(named: "attributes", in: payload) as? [MessageAttribute]
    }

    // Legacy Swift methods can be absent from the host exports. Use only
    // the checked native path so dyld can load the tweak on those hosts.
    static func schedule(_ timestamp: Int32) -> MessageAttribute? {
        guard let type = NSClassFromString("_TtC12TelegramCore36OutgoingScheduleInfoMessageAttribute") else { return nil }
        return NativeValueAccess.scalarObject(type,
            expected: [("scheduleTime", Int32.self), ("repeatPeriod", Int32?.self)]) { raw, fields in
            raw.advanced(by: fields[0].offset).assumingMemoryBound(to: Int32.self).initialize(to: timestamp)
            raw.advanced(by: fields[1].offset).assumingMemoryBound(to: Int32?.self).initialize(to: nil)
        } as? MessageAttribute
    }

    static func silent(_ attributes: [MessageAttribute]) -> [MessageAttribute]? {
        var result = attributes
        let index = result.firstIndex { String(reflecting: Swift.type(of: $0)).hasSuffix(".NotificationInfoMessageAttribute") }
        var flags: Int32 = 0
        if let index {
            guard let value = nativeStoredValue(named: "flags", in: result[index]),
                  let raw = nativeStoredValue(named: "rawValue", in: value) as? Int32 else { return nil }
            flags = raw
            if flags & 1 != 0 { return result }
        }
        guard let type = NSClassFromString("_TtC12TelegramCore32NotificationInfoMessageAttribute"),
              let fields = NativeValueAccess.fields(type, isClass: true), fields.count == 1,
              fields[0].name == "flags",
              String(reflecting: fields[0].type) == "TelegramCore.NotificationInfoMessageAttributeFlags",
              let flagFields = NativeValueAccess.fields(fields[0].type), flagFields.count == 1,
              flagFields[0].name == "rawValue", flagFields[0].type == Int32.self,
              flagFields[0].offset == 0 else { return nil }
        // Flags is a single Int32, verified from native field metadata above.
        guard let attribute = NativeValueAccess.scalarObject(type, expected: [("flags", fields[0].type)], initialize: { raw, fields in
            raw.advanced(by: fields[0].offset).assumingMemoryBound(to: Int32.self).initialize(to: flags | 1)
        }) as? MessageAttribute else { return nil }
        if let index { result[index] = attribute } else { result.append(attribute) }
        return result
    }

    static func updating(_ message: EnqueueMessage, attributes: [MessageAttribute]) -> EnqueueMessage? {
        return NativeValueAccess.replacingEnumField(message, name: "attributes", with: attributes)
    }
}
