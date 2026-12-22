import SwiftUI

/// Takes away the space around what a toolbar item shows: `<ToolbarItem style="contentMarginsRemoved()">`.
@available(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *)
public enum ContentMarginsRemovedModifier: Sendable {
    case contentMarginsRemoved(Bool)
}

@available(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *)
extension ContentMarginsRemovedModifier: RuntimeViewModifier, FyreElementModifier {
    public static var baseName: String { "contentMarginsRemoved" }
    static var tagNames: [String] { ["ToolbarItem", "ToolbarItemGroup"] }

    public init(syntax: ModifierCall) throws {
        let modifier = "ContentMarginsRemovedModifier"
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: modifier)
        self = .contentMarginsRemoved(try syntax.parseDefaultUnlabeledArgument(
            at: 0, name: "removed", default: true, modifier: modifier
        ))
    }

    public func body(content: Content) -> some View {
        content.modifier(FyreMisplacedModifier(name: Self.baseName, tagNames: Self.tagNames))
    }
}
