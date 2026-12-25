import SwiftUI
import UniformTypeIdentifiers

/// Gives the page the files and texts that people drop on an element.
#if os(iOS) || os(macOS) || os(visionOS)
enum OnDropModifier: @unchecked Sendable {
    case onDrop(of: [UTType], isTargeted: String?, perform: String)
}

extension OnDropModifier: RuntimeViewModifier {
    static var baseName: String { "onDrop" }
    static var attributeReferences: [String] { ["isTargeted"] }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: ["of", "isTargeted", "perform"],
            maxUnlabeled: 0,
            modifier: "OnDropModifier"
        )

        let supportedTypes = try syntax.contentTypes(named: "of", modifier: "OnDropModifier")

        let isTargeted: String?
        if let targetArg = syntax.argument(named: "isTargeted") {
            if targetArg.expression.isNil {
                isTargeted = nil
            } else if case .attr(let attrName, _, _) = targetArg.expression {
                let name = ModifierArgument(label: "isTargeted", expression: .identifier(attrName))
                isTargeted = try FyreEventName(name, modifier: "OnDropModifier").rawValue
            } else {
                isTargeted = try FyreEventName(targetArg, modifier: "OnDropModifier").rawValue
            }
        } else {
            isTargeted = nil
        }

        let perform = try syntax.argument(named: "perform").map {
            try FyreEventName($0, modifier: "OnDropModifier").rawValue
        } ?? "itemDrop"

        self = .onDrop(of: supportedTypes, isTargeted: isTargeted, perform: perform)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .onDrop(let supportedTypes, let isTargeted, let perform):
            FyreDropTarget(content: _content, types: supportedTypes, event: perform, isTargetedEvent: isTargeted)
        }
    }
}
#endif
