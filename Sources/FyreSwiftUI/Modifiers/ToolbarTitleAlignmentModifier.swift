import SwiftUI

#if os(iOS) && compiler(>=6.4.2)
/// Where the title of a navigation bar stands: `style="toolbarTitleAlignment(.center)"`, or `.leading` or
/// `.automatic`.
@available(iOS 27.2, *)
public enum ToolbarTitleAlignmentModifier: Sendable {
    case toolbarTitleAlignment(ToolbarTitleAlignment)
}

@available(iOS 27.2, *)
extension ToolbarTitleAlignmentModifier: RuntimeViewModifier {
    public static var baseName: String { "toolbarTitleAlignment" }

    public init(syntax: ModifierCall) throws {
        let modifier = "ToolbarTitleAlignmentModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        self = .toolbarTitleAlignment(try syntax.parseUnlabeledArgument(at: 0, name: "alignment", modifier: modifier))
    }

    public func body(content: Content) -> some View {
        switch self {
        case .toolbarTitleAlignment(let alignment):
            content.toolbarTitleAlignment(alignment)
        }
    }
}
#endif
