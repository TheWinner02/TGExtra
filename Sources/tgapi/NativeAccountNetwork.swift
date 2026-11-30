import Foundation

func nativeStoredValue(named name: String, in object: Any) -> Any? {
    var currentMirror: Mirror? = Mirror(reflecting: object)
    while let mirror = currentMirror {
        for child in mirror.children where child.label == name {
            let optional = Mirror(reflecting: child.value)
            if optional.displayStyle == .optional { return optional.children.first?.value }
            return child.value
        }
        currentMirror = mirror.superclassMirror
    }
    return nil
}

// Database identity does not depend on the active MTProto implementation.
// Both the legacy and switching/Rust networks retain their MTContext.
enum NativeAccountNetwork {
    static func path(_ account: Any) -> String? {
        if let network = nativeStoredValue(named: "network", in: account),
           let path = nativeStoredValue(named: "basePath", in: network) as? String,
           !path.isEmpty { return path }
        return nil
    }

    static func context(_ network: Any) -> AnyObject? {
        if let context = nativeStoredValue(named: "context", in: network),
           Mirror(reflecting: context).displayStyle == .class { return context as AnyObject }
        // Older builds can expose only the legacy transport.
        if let transport = nativeStoredValue(named: "mtProto", in: network) as? NSObject,
           transport.responds(to: NSSelectorFromString("context")) {
            return transport.value(forKey: "context") as AnyObject?
        }
        return nil
    }

    static func matches(_ context: AnyObject, eventSource: AnyObject) -> Bool {
        if context === eventSource { return true }
        if let source = eventSource as? NSObject,
           source.responds(to: NSSelectorFromString("context")),
           let sourceContext = source.value(forKey: "context") as AnyObject?,
           sourceContext === context { return true }
        // Serialization.parseMessage is shared by MtProtoKit and Rust. Compare
        // the exact serialization instance owned by this account's MTContext.
        if let object = context as? NSObject,
           object.responds(to: NSSelectorFromString("serialization")),
           let serialization = object.value(forKey: "serialization") as AnyObject? {
            return serialization === eventSource
        }
        return false
    }
}
