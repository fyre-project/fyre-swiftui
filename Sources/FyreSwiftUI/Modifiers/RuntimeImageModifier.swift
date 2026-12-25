import SwiftUI

/// Protocol for modifiers that can be applied directly to `SwiftUI.Image` (not just `View`).
@MainActor
protocol RuntimeImageModifier: SendableMetatype {
    /// The base name of the modifier function (e.g., `"resizable"`).
    nonisolated static var baseName: String { get }

    /// Initialize from modifier call syntax.
    nonisolated init(syntax: ModifierCall) throws

    /// Apply the modifier to `Image` content.
    func imageBody(content: SwiftUI.Image) -> SwiftUI.Image
}

/// Type-erased wrapper for `RuntimeImageModifier`.
@MainActor
struct AnyRuntimeImageModifier: @unchecked Sendable {
    private let _imageBody: @MainActor (SwiftUI.Image) -> SwiftUI.Image

    init<M: RuntimeImageModifier>(_ modifier: M) {
        self._imageBody = { @MainActor image in
            modifier.imageBody(content: image)
        }
    }

    /// A modifier of the app.
    init(_ body: @escaping @MainActor (SwiftUI.Image) -> SwiftUI.Image) {
        _imageBody = body
    }

    func imageBody(content: SwiftUI.Image) -> SwiftUI.Image {
        _imageBody(content)
    }
}
