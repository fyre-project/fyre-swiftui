import SwiftUI
import FyreBridge

/// Modifier for programmatically presenting the find and replace interface
/// using unidirectional `attr(name)` reads and standard upward `"dismiss"`/`"change"` events.
#if os(iOS) || os(macOS) || os(visionOS)
@available(iOS 16.0, macOS 26.0, *)
@MainActor
public enum FindNavigatorModifier: @unchecked Sendable {
    case findNavigator(isPresented: NodeAttributeReference<Bool>)
}

@available(iOS 16.0, macOS 26.0, *)
extension FindNavigatorModifier: RuntimeViewModifier {
    public static var baseName: String { "findNavigator" }
    public static var attributeReferences: [String] { ["isPresented"] }

    public init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: ["isPresented"], maxUnlabeled: 0, modifier: "FindNavigatorModifier")
        guard let isPresented = syntax.argument(named: "isPresented").flatMap({ NodeAttributeReference<Bool>(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "FindNavigatorModifier", argument: "isPresented")
        }
        self = .findNavigator(isPresented: isPresented)
    }

    @ViewBuilder
    public func body(content _content: Content) -> some View {
        FindNavigatorModifierBody(modifier: self, content: _content)
    }
}

@available(iOS 16.0, macOS 26.0, *)
private struct FindNavigatorModifierBody: View {
    let modifier: FindNavigatorModifier
    let content: FindNavigatorModifier.Content

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    private var activeNode: FyreNode? { node ?? fyreContext.node }
    private var activeSession: FyreTabSession? { session ?? fyreContext.session }
    private var effectiveFrozen: Bool { isFrozenSnapshot || fyreContext.isFrozenSnapshot }

    var body: some View {
        if let activeNode, let activeSession {
            switch modifier {
            case .findNavigator(let isPresented):
                let binding = effectiveFrozen ? .constant(false) : isPresented.presentationBinding(node: activeNode, session: activeSession)
                FyreStylePresentation(isPresented: binding) { binding, _ in
                    content.findNavigator(isPresented: binding)
                }
            }
        } else {
            content
        }
    }
}
#endif
