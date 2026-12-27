import SwiftUI

#if os(iOS) || os(macOS) || os(visionOS)
/// How the header and the cells of a table column are aligned: `<TableColumn style="alignment(.trailing)">`, or
/// `.leading`, `.center`, `.numeric` or `.numeric("arab")`.
enum AlignmentModifier: Sendable {
    case alignment(TableColumnAlignment)
}

extension AlignmentModifier: RuntimeViewModifier, FyreElementModifier {
    static var baseName: String { "alignment" }
    static var tagNames: [String] { ["TableColumn"] }

    init(syntax: ModifierCall) throws {
        let modifier = "AlignmentModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        guard let alignment: TableColumnAlignment = try syntax.parseOptionalUnlabeledArgument(
            at: 0, name: "alignment", modifier: modifier
        ) else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "alignment")
        }
        self = .alignment(alignment)
    }

    func body(content: Content) -> some View {
        content.modifier(FyreMisplacedModifier(name: Self.baseName, tagNames: Self.tagNames))
    }
}

extension TableColumnAlignment: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        if case .call(let call) = syntax {
            guard call.callee.memberName(allowingBase: "TableColumnAlignment") == "numeric", call.arguments.count == 1,
                  call.arguments[0].label == nil, let system = String(syntax: call.arguments[0].expression)
            else { return nil }
            self = .numeric(Locale.NumberingSystem(system))
            return
        }
        switch syntax.memberName(allowingBase: "TableColumnAlignment") {
        case "automatic": self = .automatic
        case "leading": self = .leading
        case "center": self = .center
        case "trailing": self = .trailing
        case "numeric": self = .numeric
        default: return nil
        }
    }
}
#endif
