import SwiftUI

#if os(iOS)

/// The title of the screen that a document app starts with: `documentLaunchTitle("Notes")`.
@available(iOS 27.0, *)
public enum DocumentLaunchTitleModifier: @unchecked Sendable {
    case documentLaunchTitle(String)
}

@available(iOS 27.0, *)
extension DocumentLaunchTitleModifier: RuntimeViewModifier {
    public static var baseName: String { "documentLaunchTitle" }

    public init(syntax: ModifierCall) throws {
        let modifier = "DocumentLaunchTitleModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        self = .documentLaunchTitle(try syntax.parseUnlabeledArgument(at: 0, name: "title", modifier: modifier))
    }

    public func body(content: Content) -> some View {
        switch self {
        case .documentLaunchTitle(let value):
            content.documentLaunchTitle(value)
        }
    }
}
#endif
