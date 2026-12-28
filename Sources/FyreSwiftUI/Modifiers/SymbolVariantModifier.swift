import SwiftUI
/// Chooses another form of the symbols inside: `.fill`, `.slash`, `.circle`, `.square`, `.rectangle`, or several at once, such as `.circle.fill`.
///
/// ```vml
/// <HStack style="symbolVariant(.circle.fill)">
///     <Image systemName="play" />
///     <Image systemName="pause" />
/// </HStack>
/// ```
enum SymbolVariantModifier: @unchecked Sendable {
    case symbolVariant(SymbolVariants)
}

extension SymbolVariantModifier: RuntimeViewModifier {
    static var baseName: String { "symbolVariant" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: [],
            maxUnlabeled: 1,
            modifier: "SymbolVariantModifier"
        )
        guard let arg = syntax.unlabeledArgument(at: 0) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "SymbolVariantModifier", argument: "variant")
        }
        guard let variant = SymbolVariants(syntax: arg.expression) else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: "SymbolVariantModifier",
                argument: "variant",
                reason: "could not parse '\(arg.expression.boundedDescription())' as SymbolVariants"
            )
        }
        self = .symbolVariant(variant)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .symbolVariant(let variant):
            _content.symbolVariant(variant)
        }
    }
}
