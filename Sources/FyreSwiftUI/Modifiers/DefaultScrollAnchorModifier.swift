import SwiftUI

/// Modifier for setting the default scroll anchor.
///
/// Usage:
/// ```html
/// <scrollview modifiers="defaultScrollAnchor(.top)">...</scrollview>
/// <scrollview modifiers="defaultScrollAnchor(.center)">...</scrollview>
/// <scrollview modifiers="defaultScrollAnchor(.bottom)">...</scrollview>
/// <scrollview modifiers="defaultScrollAnchor(.bottom, for: .sizeChanges)">...</scrollview>
/// ```
@available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *)
public enum DefaultScrollAnchorModifier: @unchecked Sendable {
    case defaultScrollAnchor(UnitPoint?)
    case anchorForRole(UnitPoint?, ScrollAnchorRole)
}

@available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *)
extension DefaultScrollAnchorModifier: RuntimeViewModifier {
    public static var baseName: String { "defaultScrollAnchor" }

    public init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: ["for"], maxUnlabeled: 1, modifier: "DefaultScrollAnchorModifier")
        let anchor: UnitPoint? = try syntax.parseOptionalUnlabeledArgument(at: 0, name: "anchor", modifier: "DefaultScrollAnchorModifier")
        if let anchor {
            guard anchor.x.isFinite, anchor.y.isFinite else {
                throw ModifierParseError.invalidArgumentValue(modifier: "DefaultScrollAnchorModifier", argument: "anchor", reason: "anchor coordinates must be finite")
            }
        }
        guard let argument = syntax.argument(named: "for") else {
            self = .defaultScrollAnchor(anchor)
            return
        }
        // With a role, SwiftUI needs the anchor.
        guard syntax.unlabeledArgument(at: 0) != nil else {
            throw ModifierParseError.missingRequiredArgument(modifier: "DefaultScrollAnchorModifier", argument: "anchor")
        }
        guard let role = ScrollAnchorRole(syntax: argument.expression) else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: "DefaultScrollAnchorModifier", argument: "for", reason: "expected initialOffset, sizeChanges or alignment"
            )
        }
        self = .anchorForRole(anchor, role)
    }

    @ViewBuilder
    public func body(content _content: Content) -> some View {
        switch self {
        case .defaultScrollAnchor(let anchor):
            _content.defaultScrollAnchor(anchor)
        case .anchorForRole(let anchor, let role):
            _content.defaultScrollAnchor(anchor, for: role)
        }
    }
}

extension ScrollAnchorRole: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBase: "ScrollAnchorRole") {
        case "initialOffset": self = .initialOffset
        case "sizeChanges": self = .sizeChanges
        case "alignment": self = .alignment
        default: return nil
        }
    }
}
