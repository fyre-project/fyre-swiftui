import SwiftUI

/// Makes the symbols inside larger or smaller than the text next to them: `.small`, `.medium` or `.large`.
///
/// ```vml
/// <Label systemImage="star.fill" style="imageScale(.large)">Best of the week</Label>
/// ```
enum ImageScaleModifier: @unchecked Sendable {
    case imageScale(Image.Scale)
}

extension ImageScaleModifier: RuntimeViewModifier {
    static var baseName: String { "imageScale" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: "ImageScaleModifier")
        guard let scale = syntax.unlabeledArgument(at: 0).flatMap({ Image.Scale(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "ImageScaleModifier", argument: "scale")
        }
        self = .imageScale(scale)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .imageScale(let scale):
            _content.imageScale(scale)
        }
    }
}
