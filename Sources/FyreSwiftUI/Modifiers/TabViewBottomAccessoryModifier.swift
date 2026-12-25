import SwiftUI
/// Modifier for `tabViewBottomAccessory` (iOS 26.0+, with `isEnabled` 26.1+).
#if os(iOS)
public enum TabViewBottomAccessoryModifier: @unchecked Sendable {
    case tabViewBottomAccessory(isEnabled: Bool?, content: ViewReference)
}

extension TabViewBottomAccessoryModifier: RuntimeViewModifier {
    public static var baseName: String { "tabViewBottomAccessory" }

    public init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: ["isEnabled", "content"],
            maxUnlabeled: 0,
            modifier: "TabViewBottomAccessoryModifier"
        )
        guard let contentArg = syntax.argument(named: "content") else {
            throw ModifierParseError.missingRequiredArgument(modifier: "TabViewBottomAccessoryModifier", argument: "content")
        }
        guard let content = ViewReference(syntax: contentArg.expression) else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: "TabViewBottomAccessoryModifier",
                argument: "content",
                reason: "expected a template slot identifier"
            )
        }
        var isEnabled: Bool?
        if let argument = syntax.argument(named: "isEnabled") {
            guard #available(iOS 26.1, *) else {
                throw ModifierParseError.invalidArgumentValue(
                    modifier: "TabViewBottomAccessoryModifier", argument: "isEnabled", reason: "needs OS 26.1"
                )
            }
            guard let value = Bool(syntax: argument.expression) else {
                throw ModifierParseError.invalidArgumentValue(
                    modifier: "TabViewBottomAccessoryModifier", argument: "isEnabled", reason: "expected true or false"
                )
            }
            isEnabled = value
        }
        self = .tabViewBottomAccessory(isEnabled: isEnabled, content: content)
    }

    @ViewBuilder
    public func body(content _content: Content) -> some View {
        switch self {
        case .tabViewBottomAccessory(let isEnabled, let content):
            if #available(iOS 26.0, *) {
                TabViewBottomAccessoryHost(isEnabled: isEnabled, accessoryContent: content, content: _content)
            } else {
                _content
            }
        }
    }
}

@available(iOS 26.0, *)
private struct TabViewBottomAccessoryHost<Content: View>: View {
    let isEnabled: Bool?
    let accessoryContent: ViewReference
    let content: Content

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(\.fyreContext) private var fyreContext

    var body: some View {
        let activeNode = node ?? fyreContext.node
        let boundContext = activeNode.map { fyreContext.withNode($0) } ?? fyreContext

        let accessory = accessoryContent
            .environment(activeNode)
            .environment(\.fyreContext, boundContext)
        if #available(iOS 26.1, *), let isEnabled {
            content.tabViewBottomAccessory(isEnabled: isEnabled) { accessory }
        } else {
            content.tabViewBottomAccessory { accessory }
        }
    }
}
#endif
