import SwiftUI
/// Hides the clock and the battery at the top of the screen. `statusBarHidden(false)` shows them.
///
/// ```vml
/// <Image systemName="film" style="statusBarHidden()" />
/// ```
#if os(iOS) || os(visionOS)
enum StatusBarHiddenModifier: @unchecked Sendable {
    case statusBarHidden(Bool)
}

extension StatusBarHiddenModifier: RuntimeViewModifier {
    static var baseName: String { "statusBarHidden" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: [],
            maxUnlabeled: 1,
            modifier: "StatusBarHiddenModifier"
        )
        let hidden: Bool = try syntax.parseDefaultUnlabeledArgument(
            at: 0,
            name: "hidden",
            default: true,
            modifier: "StatusBarHiddenModifier"
        )
        self = .statusBarHidden(hidden)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .statusBarHidden(let hidden):
            _content.statusBarHidden(hidden)
        }
    }
}
#endif
