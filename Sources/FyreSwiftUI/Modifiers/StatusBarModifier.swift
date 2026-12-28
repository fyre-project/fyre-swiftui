import SwiftUI
/// Hides the clock and the battery at the top of the screen. SwiftUI has deprecated it, and `statusBarHidden(true)` does the same.
///
/// ```vml
/// <Image systemName="film" style="statusBar(hidden: true)" />
/// ```
#if os(iOS) || os(visionOS)
enum StatusBarModifier: @unchecked Sendable {
    case statusBar(hidden: Bool)
}

extension StatusBarModifier: RuntimeViewModifier {
    static var baseName: String { "statusBar" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: ["hidden"], maxUnlabeled: 0, modifier: "StatusBarModifier")
        guard let hidden = syntax.argument(named: "hidden").flatMap({ Bool(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "StatusBarModifier", argument: "hidden")
        }
        self = .statusBar(hidden: hidden)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .statusBar(hidden: let hidden):
            _content.statusBar(hidden: hidden)
        }
    }
}
#endif
