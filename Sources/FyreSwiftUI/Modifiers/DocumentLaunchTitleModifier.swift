import SwiftUI

#if os(iOS)

/// The title of the screen that a document app starts with: `documentLaunchTitle("Notes")`.
@available(iOS 27.0, *)
enum DocumentLaunchTitleModifier: @unchecked Sendable {
    case documentLaunchTitle(String)
}

@available(iOS 27.0, *)
extension DocumentLaunchTitleModifier: RuntimeViewModifier {
    static var baseName: String { "documentLaunchTitle" }

    init(syntax: ModifierCall) throws {
        let modifier = "DocumentLaunchTitleModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        self = .documentLaunchTitle(try syntax.parseUnlabeledArgument(at: 0, name: "title", modifier: modifier))
    }

    func body(content: Content) -> some View {
        switch self {
        case .documentLaunchTitle(let value):
            content.documentLaunchTitle(value)
        }
    }
}
#endif
