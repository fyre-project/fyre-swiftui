import SwiftUI

/// `textVariant(.sizeDependent)`. SwiftUI makes a `View` of the `Text`, so the `<Text>` view applies it last.
@MainActor
enum TextVariantModifier: RuntimeTextModifier {
    case fixed
    case sizeDependent

    static let baseName = "textVariant"

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: "TextVariantModifier")
        let base = ["TextVariantPreference"]
        switch syntax.unlabeledArgument(at: 0)?.expression.memberName(allowingBases: base) {
        case "fixed": self = .fixed
        case "sizeDependent": self = .sizeDependent
        default:
            throw ModifierParseError.missingRequiredArgument(modifier: "TextVariantModifier", argument: "preference")
        }
    }

    var usesSizeDependentVariant: Bool? { self == .sizeDependent }

    func textBody(content: SwiftUI.Text) -> SwiftUI.Text {
        content
    }
}
