import SwiftUI

/// Lets the user move and hide the tabs of a sidebar, and keeps what they have done in an attribute:
/// `<TabView tabs="" style="tabViewCustomization(attr(tabs))">`.
@available(iOS 18.0, macOS 15.0, tvOS 18.0, visionOS 2.0, watchOS 11.0, *)
@MainActor
enum TabViewCustomizationModifier: @unchecked Sendable {
    case customizationReference(NodeAttributeReference<String>)
    case customizationNone
}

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
            guard let attrRef = NodeAttributeReference<String>(syntax: firstArg.expression) else {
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
    @Environment(\.fyreContext) private var fyreContext

    /// How the user has arranged the tabs, until the page asks for something else.
    @State private var arranged: TabViewCustomization?
    /// What there is before. It is kept, because two new ones are not equal.
    @State private var untouched = TabViewCustomization()

    var body: some View {
        if case .customizationReference(let reference) = modifier, let node = node ?? fyreContext.node {
            let attribute = reference.attributeName
            content
                .tabViewCustomization(Binding(
                    get: { arranged ?? node.arrangement(attribute) ?? untouched },
                    // SwiftUI can write what it has read, which the user has not done.
                    set: { if $0 != (arranged ?? node.arrangement(attribute) ?? untouched) { arranged = $0 } }
                ))
                .modifier(FyreArrangementSync(node: node, attribute: attribute, arranged: $arranged))
        } else {
            content
                .tabViewCustomization($untouched)
        }
    }
}
#endif
