import SwiftUI
/// Fills a sheet, a cover or a popover, with a color, a gradient or a material. It belongs on what they show.
///
/// ```vml
/// <VStack showsNote="false" style="sheet(isPresented: attr(showsNote), content: :note)">
///     <Text>One note</Text>
///     <Text template="note" style="presentationBackground(.yellow)">Answer Ada</Text>
/// </VStack>
/// ```
///
/// `presentationBackground(content: :paper)` takes the background from a template of the same element. It can also have an `alignment`.
enum PresentationBackgroundModifier: @unchecked Sendable {
    case presentationBackgroundStyle(AnyShapeStyle)
    case presentationBackgroundContent(alignment: Alignment, content: ViewReference)
}

extension PresentationBackgroundModifier: RuntimeViewModifier {
    static var baseName: String { "presentationBackground" }

    init(syntax: ModifierCall) throws {
        // Try content-based variant first
        if let contentArg = syntax.argument(named: "content") {
            try syntax.validateArguments(
                allowedLabels: ["alignment", "content"],
                maxUnlabeled: 0,
                modifier: "PresentationBackgroundModifier"
            )
            guard let content = ViewReference(syntax: contentArg.expression) else {
                throw ModifierParseError.invalidArgumentValue(
                    modifier: "PresentationBackgroundModifier",
                    argument: "content",
                    reason: "expected a template slot identifier"
                )
            }
            let alignment: Alignment = try syntax.parseDefaultArgument(
                named: "alignment",
                default: .center,
                modifier: "PresentationBackgroundModifier"
            )
            self = .presentationBackgroundContent(alignment: alignment, content: content)
            return
        }

        // Try style-based variant
        try syntax.validateArguments(
            allowedLabels: [],
            maxUnlabeled: 1,
            modifier: "PresentationBackgroundModifier"
        )
        guard let styleArg = syntax.unlabeledArgument(at: 0) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "PresentationBackgroundModifier", argument: "style")
        }
        guard let style = AnyShapeStyle(syntax: styleArg.expression) else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: "PresentationBackgroundModifier",
                argument: "style",
                reason: "could not parse '\(styleArg.expression.boundedDescription())' as ShapeStyle"
            )
        }
        self = .presentationBackgroundStyle(style)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .presentationBackgroundStyle(let style):
            _content.presentationBackground(style)
        case .presentationBackgroundContent(alignment: let alignment, content: let content):
            PresentationBackgroundContentHost(alignment: alignment, backgroundContent: content, content: _content)
        }
    }
}

private struct PresentationBackgroundContentHost<Content: View>: View {
    let alignment: Alignment
    let backgroundContent: ViewReference
    let content: Content

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(\.fyreContext) private var fyreContext

    var body: some View {
        let activeNode = node ?? fyreContext.node
        let boundContext = activeNode.map { fyreContext.withNode($0) } ?? fyreContext

        content.presentationBackground(alignment: alignment) {
            backgroundContent
                .environment(activeNode)
                .environment(\.fyreContext, boundContext)
        }
    }
}
