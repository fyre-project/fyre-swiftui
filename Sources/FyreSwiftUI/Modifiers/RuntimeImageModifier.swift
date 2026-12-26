import SwiftUI

/// How many pixels of its file an image needs.
enum ImagePixels {
    /// As many as without the modifier.
    case unchanged
    /// As many as its view has on the screen, because the modifier stretches the whole image to the size of the view.
    case ofView
    /// All of them.
    case all
}

/// Protocol for modifiers that can be applied directly to `SwiftUI.Image` (not just `View`).
@MainActor
protocol RuntimeImageModifier: SendableMetatype {
    /// The base name of the modifier function (e.g., `"resizable"`).
    nonisolated static var baseName: String { get }

    /// Initialize from modifier call syntax.
    nonisolated init(syntax: ModifierCall) throws

    /// How many pixels the image needs with this modifier.
    var pixels: ImagePixels { get }

    /// Apply the modifier to `Image` content.
    func imageBody(content: SwiftUI.Image) -> SwiftUI.Image
}

extension RuntimeImageModifier {
    var pixels: ImagePixels { .unchanged }
}

/// Type-erased wrapper for `RuntimeImageModifier`.
@MainActor
struct AnyRuntimeImageModifier: @unchecked Sendable {
    let pixels: ImagePixels
    private let _imageBody: @MainActor (SwiftUI.Image) -> SwiftUI.Image

    init<M: RuntimeImageModifier>(_ modifier: M) {
        pixels = modifier.pixels
        self._imageBody = { @MainActor image in
            modifier.imageBody(content: image)
        }
    }

    /// A modifier of the app. Nobody knows what it does with the image.
    init(_ body: @escaping @MainActor (SwiftUI.Image) -> SwiftUI.Image) {
        pixels = .all
        _imageBody = body
    }

    func imageBody(content: SwiftUI.Image) -> SwiftUI.Image {
        _imageBody(content)
    }
}

extension [AnyRuntimeImageModifier] {
    /// Whether an image with these modifiers needs all pixels of its file.
    @MainActor
    var needAllPixels: Bool {
        contains { $0.pixels == .all } || !contains { $0.pixels == .ofView }
    }
}
