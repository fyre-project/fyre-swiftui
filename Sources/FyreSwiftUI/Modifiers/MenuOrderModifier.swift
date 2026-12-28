import SwiftUI

/// Says in which order a `<Menu>` shows its items. With `.fixed`, the first one is always on top. With `.priority`, which only an iPhone, iPad and
/// Apple Vision Pro have, it is next to the finger. `.automatic` leaves that to the system.
///
/// ```vml
/// <Menu title="Sort" style="menuOrder(.fixed)">
///     <Button>By name</Button>
///     <Button>By date</Button>
/// </Menu>
/// ```
enum MenuOrderModifier: @unchecked Sendable {
    case menuOrder(MenuOrder)
}

extension MenuOrderModifier: RuntimeViewModifier {
    static var baseName: String { "menuOrder" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: "MenuOrderModifier")
        guard let order = syntax.unlabeledArgument(at: 0).flatMap({ MenuOrder(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "MenuOrderModifier", argument: "order")
        }
        self = .menuOrder(order)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .menuOrder(let order):
            _content.menuOrder(order)
        }
    }
}
