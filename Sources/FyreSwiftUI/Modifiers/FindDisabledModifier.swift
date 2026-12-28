import SwiftUI

/// Takes the search away from a `<TextEditor>`. `replaceDisabled()` only takes away that people can replace what they find.
///
/// ```vml
/// <TextEditor name="letter" style="findDisabled()" />
/// ```
#if os(iOS) || os(macOS) || os(visionOS)
enum FindDisabledModifier: @unchecked Sendable {
    case findDisabled(Bool)
}

extension FindDisabledModifier: RuntimeViewModifier {
    static var baseName: String { "findDisabled" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: "FindDisabledModifier")
        let disabled: Bool = try syntax.parseDefaultUnlabeledArgument(at: 0, name: "isDisabled", default: true, modifier: "FindDisabledModifier")
        self = .findDisabled(disabled)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .findDisabled(let disabled):
            _content.findDisabled(disabled)
        }
    }
}
#endif
