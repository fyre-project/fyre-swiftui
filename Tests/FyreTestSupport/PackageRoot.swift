import Foundation

/// Root directory of the `fyre-swiftui` package.
///
/// `scripts/test-package.sh` exports `FYRE_PACKAGE_ROOT` when running unpacked test bundles
/// on another Mac so tests that read source files work regardless of where the bundle was compiled (#521).
public func fyrePackageRoot(filePath: String = #filePath) -> URL {
    if let root = ProcessInfo.processInfo.environment["FYRE_PACKAGE_ROOT"], !root.isEmpty {
        return URL(filePath: root, directoryHint: .isDirectory)
    }
    return URL(filePath: filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
}
