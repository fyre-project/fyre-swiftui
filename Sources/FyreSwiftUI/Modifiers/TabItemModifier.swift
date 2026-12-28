import SwiftUI
/// Gives a view in a `<TabView>` the label of its tab, from a template. SwiftUI has deprecated it, and recommends a `<Tab>`.
///
/// ```vml
/// <TabView>
///     <Text style="tabItem(:tab)">
///         Water the plants
///         <Label template="tab" systemImage="sun.max">Today</Label>
///     </Text>
/// </TabView>
/// ```
enum TabItemModifier: @unchecked Sendable {
    case tabItem(ViewReference)
}

extension TabItemModifier: RuntimeViewModifier {
    static var baseName: String { "tabItem" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: [],
            maxUnlabeled: 1,
            modifier: "TabItemModifier"
        )
        guard let labelArg = syntax.unlabeledArgument(at: 0) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "TabItemModifier", argument: "label")
        }
        guard let label = ViewReference(syntax: labelArg.expression) else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: "TabItemModifier",
                argument: "label",
                reason: "expected a template slot identifier"
            )
        }
        self = .tabItem(label)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .tabItem(let label):
            TabItemHost(label: label, content: _content)
        }
    }
}

private struct TabItemHost<Content: View>: View {
    let label: ViewReference
    let content: Content

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(\.fyreContext) private var fyreContext

    var body: some View {
        let activeNode = node ?? fyreContext.node
        let boundContext = activeNode.map { fyreContext.withNode($0) } ?? fyreContext

        content.tabItem {
            label
                .environment(activeNode)
                .environment(\.fyreContext, boundContext)
        }
    }
}
