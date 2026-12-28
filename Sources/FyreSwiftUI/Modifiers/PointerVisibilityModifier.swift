import SwiftUI
#if os(macOS) || os(tvOS) || os(visionOS)
/// Hides the pointer of a Mac over an element: `.hidden`, `.visible` or `.automatic`.
///
/// ```vml
/// <Image systemName="film" style="pointerVisibility(.hidden)" />
/// ```
enum PointerVisibilityModifier: @unchecked Sendable {
    case pointerVisibility(Visibility)
}

extension PointerVisibilityModifier: RuntimeViewModifier {
    static var baseName: String { "pointerVisibility" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: [],
            maxUnlabeled: 1,
            modifier: "PointerVisibilityModifier"
        )
        guard let arg = syntax.unlabeledArgument(at: 0) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "PointerVisibilityModifier", argument: "visibility")
        }
        guard let visibility = Visibility(syntax: arg.expression) else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: "PointerVisibilityModifier",
                argument: "visibility",
                reason: "could not parse '\(arg.expression.boundedDescription())' as Visibility"
            )
        }
        self = .pointerVisibility(visibility)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .pointerVisibility(let visibility):
            #if os(macOS)
            _content.pointerVisibility(visibility)
            #else
            let _ = visibility
            _content
            #endif
        }
    }
}
#endif
