import SwiftUI

/// Modifier for ignoring safe area insets.
///
/// Usage:
/// ```html
/// <vstack modifiers="ignoresSafeArea()">
/// <vstack modifiers="ignoresSafeArea(.keyboard)">
/// <vstack modifiers="ignoresSafeArea(.all, edges: .bottom)">
/// <!-- Where the view goes in the area that it gets, from OS 27 -->
/// <vstack modifiers="ignoresSafeArea(alignment: .top)">
/// ```
public enum IgnoresSafeAreaModifier: @unchecked Sendable {
    case ignoresSafeArea(SafeAreaRegions, edges: Edge.Set)
    case aligned(SafeAreaRegions, edges: Edge.Set, alignment: Alignment?)
}

extension IgnoresSafeAreaModifier: RuntimeViewModifier {
    public static var baseName: String { "ignoresSafeArea" }

    public init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: ["edges", "alignment"], maxUnlabeled: 1, modifier: "IgnoresSafeAreaModifier")
        let regions: SafeAreaRegions = try syntax.parseDefaultUnlabeledArgument(at: 0, name: "regions", default: .all, modifier: "IgnoresSafeAreaModifier")
        let edges: Edge.Set = try syntax.parseDefaultArgument(named: "edges", default: .all, modifier: "IgnoresSafeAreaModifier")
        guard syntax.argument(named: "alignment") != nil else {
            self = .ignoresSafeArea(regions, edges: edges)
            return
        }
        let alignment: Alignment? = try syntax.parseOptionalArgument(named: "alignment", modifier: "IgnoresSafeAreaModifier")
        guard #available(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *) else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: "IgnoresSafeAreaModifier", argument: "alignment", reason: "needs OS 27"
            )
        }
        self = .aligned(regions, edges: edges, alignment: alignment)
    }

    @ViewBuilder
    public func body(content _content: Content) -> some View {
        switch self {
        case .ignoresSafeArea(let regions, let edges):
            _content.ignoresSafeArea(regions, edges: edges)
        case .aligned(let regions, let edges, let alignment):
            if #available(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *) {
                _content.ignoresSafeArea(regions, edges: edges, alignment: alignment)
            } else {
                _content
            }
        }
    }
}
