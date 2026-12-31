// Resolve the real host type through the Swift runtime. Referring directly
// to EnqueueMessage.self here would call the accessor we are supplying.
private let nativeEnqueueMessageType = _typeByName("12TelegramCore14EnqueueMessageO")

@_cdecl("TGExtraFEResolveEnqueueMessageMetadata")
func TGExtraFEResolveEnqueueMessageMetadata() -> UnsafeRawPointer? {
    guard let type = nativeEnqueueMessageType else { return nil }
    return unsafeBitCast(type, to: UnsafeRawPointer.self)
}
