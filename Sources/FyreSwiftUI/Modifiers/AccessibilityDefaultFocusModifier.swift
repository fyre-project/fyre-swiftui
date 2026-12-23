import SwiftUI
import FyreBridge

/// Says where VoiceOver starts in a part of a page: `accessibilityDefaultFocus(attr(focus), "error")` starts at the
/// element inside with `accessibilityFocused(attr(focus), equals: "error")`.
@available(iOS 26.0, macOS 26.0, tvOS 26.0, watchOS 26.0, visionOS 26.0, *)
public enum AccessibilityDefaultFocusModifier: @unchecked Sendable {
    case defaultFocus(NodeAttributeReference<String?>, String)
}

@available(iOS 26.0, macOS 26.0, tvOS 26.0, watchOS 26.0, visionOS 26.0, *)
extension AccessibilityDefaultFocusModifier: RuntimeViewModifier {
    public static var baseName: String { "accessibilityDefaultFocus" }
    public static var attributeReferences: [String] { ["0"] }

    public init(syntax: ModifierCall) throws {
        let modifier = "AccessibilityDefaultFocusModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 2, modifier: modifier)
        guard let binding = syntax.unlabeledArgument(at: 0).flatMap({
            NodeAttributeReference<String?>(syntax: $0.expression)
        }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "binding")
        }
        guard let value = syntax.unlabeledArgument(at: 1).flatMap({
            $0.expression.memberName ?? String(syntax: $0.expression)
        }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "value")
        }
        self = .defaultFocus(binding, value)
    }

    public func body(content: Content) -> some View {
        switch self {
        case .defaultFocus(let reference, let value):
            AccessibilityDefaultFocusBody(reference: reference, value: value, content: content)
        }
    }
}

@available(iOS 26.0, macOS 26.0, tvOS 26.0, watchOS 26.0, visionOS 26.0, *)
private struct AccessibilityDefaultFocusBody<Content: View>: View {
    let reference: NodeAttributeReference<String?>
    let value: String
    let content: Content

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot
    @AccessibilityFocusState private var focus: String?

    var body: some View {
        if let node = node ?? fyreContext.node, let session = session ?? fyreContext.session {
            let page = reference.changeBinding(node: node, session: session, isFromUser: false)
                .readOnly(isFrozenSnapshot || fyreContext.isFrozenSnapshot)
            content
                .environment(\.fyreDefaultFocusArea, DefaultFocusArea(attribute: reference.attributeName, focus: $focus))
                .accessibilityDefaultFocus($focus, value)
                .onChange(of: focus) { page.wrappedValue = focus }
                .onAppear { if page.wrappedValue != nil { focus = page.wrappedValue } }
                .onChange(of: page.wrappedValue) { focus = page.wrappedValue }
        } else {
            content
        }
    }
}

/// The part of a page that has `accessibilityDefaultFocus`.
struct DefaultFocusArea {
    let attribute: String
    let focus: AccessibilityFocusState<String?>.Binding
}

extension EnvironmentValues {
    @Entry var fyreDefaultFocusArea: DefaultFocusArea?
}
