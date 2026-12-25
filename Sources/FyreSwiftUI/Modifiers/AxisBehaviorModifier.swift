import SwiftUI

#if canImport(SwiftUI, _version: 8.1)
/// Whether a toolbar item goes into a vertical bar: `<ToolbarItem style="axisBehavior(.horizontalOnly)">`, or
/// `.verticalPreferred` or `.automatic`. All but `.automatic` are only on iOS.
@available(iOS 27.1, macOS 27.1, tvOS 27.1, watchOS 27.1, visionOS 27.1, *)
public enum AxisBehaviorModifier: Sendable {
    case axisBehavior(ToolbarItemAxisBehavior)
}

@available(iOS 27.1, macOS 27.1, tvOS 27.1, watchOS 27.1, visionOS 27.1, *)
extension AxisBehaviorModifier: RuntimeViewModifier, FyreElementModifier {
    public static var baseName: String { "axisBehavior" }
    static var tagNames: [String] { ["ToolbarItem", "ToolbarItemGroup"] }

    public init(syntax: ModifierCall) throws {
        let modifier = "AxisBehaviorModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        self = .axisBehavior(try syntax.parseUnlabeledArgument(at: 0, name: "behavior", modifier: modifier))
    }

    public func body(content: Content) -> some View {
        content.modifier(FyreMisplacedModifier(name: Self.baseName, tagNames: Self.tagNames))
    }
}
#endif
