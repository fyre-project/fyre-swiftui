import SwiftUI

#if os(iOS)

/// The text under the title of the screen that a document app starts with: `documentLaunchSubtitle("All of them")`.
@available(iOS 27.0, *)
public enum DocumentLaunchSubtitleModifier: @unchecked Sendable {
    case documentLaunchSubtitle(String)
}

@available(iOS 27.0, *)
extension DocumentLaunchSubtitleModifier: RuntimeViewModifier {
    public static var baseName: String { "documentLaunchSubtitle" }

    public init(syntax: ModifierCall) throws {
        let modifier = "DocumentLaunchSubtitleModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        self = .documentLaunchSubtitle(try syntax.parseUnlabeledArgument(at: 0, name: "subtitle", modifier: modifier))
    }

    public func body(content: Content) -> some View {
        switch self {
        case .documentLaunchSubtitle(let value):
            content.documentLaunchSubtitle(value)
        }
    }
}
#endif
