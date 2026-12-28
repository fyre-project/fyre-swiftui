import SwiftUI

/// Lets an element go below the bars of the system and up to the edge of the screen. The first argument is `.all`, `.container` or `.keyboard`, and
/// `edges` says where. Without arguments, it counts for everything.
///
/// ```vml
/// <VStack style="background(.blue).ignoresSafeArea(.container, edges: .bottom)">
///     <Text>High tide at 14:20</Text>
/// </VStack>
/// ```
///
/// From version 27 of the systems on, `ignoresSafeArea(alignment: .top)` says where the element goes in the area that it gets.
enum IgnoresSafeAreaModifier: @unchecked Sendable {
    case ignoresSafeArea(SafeAreaRegions, edges: Edge.Set)
    case aligned(SafeAreaRegions, edges: Edge.Set, alignment: Alignment?)
}

extension IgnoresSafeAreaModifier: RuntimeViewModifier {
    static var baseName: String { "ignoresSafeArea" }

    init(syntax: ModifierCall) throws {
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
    func body(content _content: Content) -> some View {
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
