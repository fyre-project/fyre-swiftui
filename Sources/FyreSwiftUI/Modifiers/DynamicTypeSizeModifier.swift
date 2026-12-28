import SwiftUI

/// Gives the text inside one size, whatever people have chosen in the settings: from `.xSmall` and `.small` to `.xxxLarge`, and from
/// `.accessibility1` to `.accessibility5`.
///
/// ```vml
/// <Text style="dynamicTypeSize(.large)">Platform 9</Text>
/// ```
enum DynamicTypeSizeModifier: @unchecked Sendable {
    case dynamicTypeSize(DynamicTypeSize)
}

extension DynamicTypeSizeModifier: RuntimeViewModifier {
    static var baseName: String { "dynamicTypeSize" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: "DynamicTypeSizeModifier")
        guard let size = syntax.unlabeledArgument(at: 0).flatMap({ DynamicTypeSize(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "DynamicTypeSizeModifier", argument: "size")
        }
        self = .dynamicTypeSize(size)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .dynamicTypeSize(let size):
            _content.dynamicTypeSize(size)
        }
    }
}
