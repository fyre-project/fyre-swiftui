import SwiftUI

/// Gives the page the files and texts that people drop on an element.
#if os(iOS) || os(macOS) || os(visionOS)
public enum DropDestinationModifier: @unchecked Sendable {
    case dropDestination(action: String, isTargeted: String?)
}

extension DropDestinationModifier: RuntimeViewModifier {
    public static var baseName: String { "dropDestination" }

    public init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: ["action", "isTargeted"], maxUnlabeled: 0, modifier: "DropDestinationModifier")
        let action = try syntax.argument(named: "action").map {
            try FyreEventName($0, modifier: "DropDestinationModifier").rawValue
        } ?? "itemDrop"

        let isTargeted: String?
        if let targetedArg = syntax.argument(named: "isTargeted") {
            if targetedArg.expression.isNil {
                isTargeted = nil
            } else {
                isTargeted = try FyreEventName(targetedArg, modifier: "DropDestinationModifier").rawValue
            }
        } else {
            isTargeted = nil
        }

        self = .dropDestination(action: action, isTargeted: isTargeted)
    }

    @ViewBuilder
    public func body(content _content: Content) -> some View {
        switch self {
        case .dropDestination(let action, let isTargeted):
            FyreDropTarget(content: _content, event: action, isTargetedEvent: isTargeted)
        }
    }
}
#endif
