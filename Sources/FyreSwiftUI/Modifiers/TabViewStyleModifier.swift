import SwiftUI
/// Says how the tabs look: `.sidebarAdaptable` or `.tabBarOnly`, `.page` to swipe from one to the next, and on an Apple Watch `.verticalPage`, or
/// `.verticalPage(transitionStyle: .blur)`.
///
/// ```vml
/// <TabView style="tabViewStyle(.sidebarAdaptable)">
///     <Tab title="Recipes" systemImage="book"><Text>Bread</Text></Tab>
///     <Tab title="Shopping" systemImage="cart"><Text>Milk</Text></Tab>
/// </TabView>
/// ```
enum TabViewStyleModifier: @unchecked Sendable {
    case tabViewStyle(AnyTabViewStyle)
}

extension TabViewStyleModifier: RuntimeViewModifier {
    static var baseName: String { "tabViewStyle" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: "TabViewStyleModifier")
        var errors: [Error] = []
        do {
            guard let value0 = syntax.unlabeledArgument(at: 0).flatMap({ AnyTabViewStyle(syntax: $0.expression) }) else {
                throw ModifierParseError.missingRequiredArgument(modifier: "TabViewStyleModifier", argument: "style")
            }
            self = .tabViewStyle(value0)
            return
        } catch {
            errors.append(error)
        }
        throw ModifierParseError.noMatchingVariant(modifier: "TabViewStyleModifier", errors: errors)
    }
    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .tabViewStyle(let value0):
            _content.tabViewStyle(value0)
        }
    }
}
