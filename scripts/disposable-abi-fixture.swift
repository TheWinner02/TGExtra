// Build without library evolution, as in Telegram's SwiftSignalKit binary.
public protocol Disposable: AnyObject { func dispose() }

private var disposalCount = 0
private final class FixtureDisposable: Disposable {
    private var disposed = false
    func dispose() {
        if !disposed { disposed = true; disposalCount += 1 }
    }
}

@_silgen_name("TGExtraFEFixtureMakeDisposable")
public func makeFixtureDisposable() -> Disposable { FixtureDisposable() }

@_silgen_name("TGExtraFEFixtureDisposalCount")
public func fixtureDisposalCount() -> Int { disposalCount }
