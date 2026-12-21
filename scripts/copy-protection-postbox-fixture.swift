public protocol Peer: AnyObject {
    var protectedContent: Bool { get }
}
public final class FixturePeer: Peer {
    public let protectedContent: Bool
    public init(_ value: Bool) { protectedContent = value }
}
public final class Message {
    public let protectedContent: Bool
    public init(_ value: Bool) { protectedContent = value }
}
