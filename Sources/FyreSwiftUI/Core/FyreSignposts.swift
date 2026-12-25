import Foundation
import os

/// Low-overhead `OSSignposter` wrapper emitting Instruments intervals under `dev.fyre.crane`.
///
/// Signposts incur negligible overhead when Instruments / `xctrace` is detached while giving
/// full per-commit, cold modifier parse, and image decode flamegraphs during profiling.
enum FyreSignposts {
    static let signposter = OSSignposter(logger: FyreLoggers.engine)

    @inline(__always)
    static func beginInterval(_ name: StaticString) -> OSSignpostIntervalState {
        let id = signposter.makeSignpostID()
        return signposter.beginInterval(name, id: id)
    }

    @inline(__always)
    static func endInterval(_ name: StaticString, _ state: OSSignpostIntervalState) {
        signposter.endInterval(name, state)
    }
}
