import Foundation
import Synchronization
import FyreBridge

extension FyreAddress {
    /// Every engine reads addresses in the same way, so the first one of the app does it for all.
    private static let engine = Mutex<(any FyreEngineHost.Type)?>(nil)

    static func read(with host: any FyreEngineHost) {
        let type = type(of: host)
        engine.withLock { $0 = $0 ?? type }
    }

    /// Reads an address as a browser does it, on any thread. Returns `nil` if it is not valid, and as long as there is no engine. One that
    /// is not complete needs the address of its page.
    init?(_ address: String, relativeTo page: URL? = nil) {
        guard let engine = Self.engine.withLock({ $0 }), let address = engine.address(address, relativeTo: page) else { return nil }
        self = address
    }
}
