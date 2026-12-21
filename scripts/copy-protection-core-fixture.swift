import Postbox

extension Message {
    @inline(never)
    public func isCopyProtected() -> Bool { protectedContent }
}
extension Peer {
    public var isCopyProtectionEnabled: Bool {
        @inline(never) get { protectedContent }
    }
}
@frozen public enum EnginePeer {
    case user(FixturePeer), group(FixturePeer), channel(FixturePeer), secret(FixturePeer)
    case guest(FixturePeer), anonymous(FixturePeer), other(FixturePeer), temporary(FixturePeer)

    public var isCopyProtectionEnabled: Bool {
        @inline(never) get {
            switch self {
            case let .user(peer), let .group(peer), let .channel(peer), let .secret(peer),
                 let .guest(peer), let .anonymous(peer), let .other(peer), let .temporary(peer):
                return peer.isCopyProtectionEnabled
            }
        }
    }
}
