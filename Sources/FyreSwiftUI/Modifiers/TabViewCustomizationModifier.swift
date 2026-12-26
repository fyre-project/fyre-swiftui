import SwiftUI
import FyreBridge

/// Modifier for enabling tab view customization.
@available(iOS 18.0, macOS 15.0, tvOS 18.0, visionOS 2.0, watchOS 11.0, *)
@MainActor
enum TabViewCustomizationModifier: @unchecked Sendable {
    case customizationReference(NodeAttributeReference<TabViewCustomizationState>)
    case customizationNone
}

/// Placeholder state wrapper for `TabViewCustomization` bindings.
struct TabViewCustomizationState: @unchecked Sendable {}

@available(iOS 18.0, macOS 15.0, tvOS 18.0, visionOS 2.0, watchOS 11.0, *)
extension TabViewCustomizationModifier: RuntimeViewModifier {
    static var baseName: String { "tabViewCustomization" }
    static var attributeReferences: [String] { ["0"] }

    init(syntax: ModifierCall) throws {
        #if os(iOS) || os(macOS) || os(visionOS)
        try syntax.validateArguments(
            allowedLabels: [],
            maxUnlabeled: 1,
            modifier: "TabViewCustomizationModifier"
        )
        if let firstArg = syntax.unlabeledArgument(at: 0) {
            guard let attrRef = NodeAttributeReference<TabViewCustomizationState>(syntax: firstArg.expression) else {
                throw ModifierParseError.invalidArgumentValue(
                    modifier: "TabViewCustomizationModifier",
                    argument: "customization",
                    reason: "expected an attr(name) reference"
                )
            }
            self = .customizationReference(attrRef)
            return
        }

        self = .customizationNone
        #else
        throw ModifierParseError.noMatchingVariant(modifier: "TabViewCustomizationModifier", errors: [])
        #endif
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        #if os(iOS) || os(macOS) || os(visionOS)
        TabViewCustomizationModifierBody(modifier: self, content: _content)
        #else
        _content
        #endif
    }
}

#if os(iOS) || os(macOS) || os(visionOS)
@available(iOS 18.0, macOS 15.0, visionOS 2.0, *)
private struct TabViewCustomizationModifierBody: View {
    let modifier: TabViewCustomizationModifier
    let content: TabViewCustomizationModifier.Content

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    @State private var customization = TabViewCustomization()

    var body: some View {
        let activeNode = node ?? fyreContext.node
        let activeSession = session ?? fyreContext.session
        let frozen = isFrozenSnapshot || fyreContext.isFrozenSnapshot

        switch modifier {
        case .customizationReference(let attrRef):
            content
                .tabViewCustomization($customization)
                .onEveryChange(of: customization) { _, _ in
                    guard let activeNode, let activeSession, !activeSession.drops("change", of: activeNode, if: frozen) else { return }
                    activeSession.dispatchCustomEvent(
                        activeNode.id,
                        name: "change",
                        detail: ["attribute": attrRef.attributeName],
                        isFromUser: true
                    )
                }
        case .customizationNone:
            content
                .tabViewCustomization($customization)
        }
    }
}
#endif
