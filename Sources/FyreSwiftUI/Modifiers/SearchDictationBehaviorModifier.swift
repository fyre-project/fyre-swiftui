import SwiftUI

#if os(iOS) || os(visionOS)
enum SearchDictationBehaviorModifier: @unchecked Sendable {
    case searchDictationBehavior(TextInputDictationBehavior)
}

extension SearchDictationBehaviorModifier: RuntimeViewModifier {
    static var baseName: String { "searchDictationBehavior" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: "SearchDictationBehaviorModifier")
        guard let value = syntax.unlabeledArgument(at: 0).flatMap({ TextInputDictationBehavior(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "SearchDictationBehaviorModifier", argument: "behavior")
        }
        self = .searchDictationBehavior(value)
    }

    func body(content: Content) -> some View {
        switch self {
        case .searchDictationBehavior(let behavior):
            content.searchDictationBehavior(behavior)
        }
    }
}

extension TextInputDictationBehavior: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        if let name = syntax.memberName(allowingBase: "TextInputDictationBehavior") {
            switch name {
            case "automatic":
                self = .automatic
            #if os(visionOS)
            case "preventDictation":
                self = .preventDictation
            #endif
            default:
                return nil
            }
            return
        }

        guard case .call(let call) = syntax,
              call.callee.memberName(allowingBases: ["TextInputDictationBehavior"]) == "inline",
              call.arguments.count == 1,
              let activation = call.argument(named: "activation")?.expression
                  .memberName(allowingBases: ["TextInputDictationActivation"])
        else {
            return nil
        }
        switch activation {
        case "onSelect":
            self = .inline(activation: .onSelect)
        case "onLook":
            self = .inline(activation: .onLook)
        default:
            return nil
        }
    }
}
#endif
