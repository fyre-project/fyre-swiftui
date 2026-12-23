import FyreBridge
import FyreSwiftUI

extension FyreDialectManifest {
    /// What the client tells an engine about the built-in elements, such as where the value of a control is.
    @MainActor
    public static let standard = FyreElementRegistry.standard().makeDialectManifest()
}
