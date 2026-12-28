import SwiftUI

/// The document of a screen: `navigationDocument(URL(string: "/report"))`, or `navigationDocument(attr(report))`, with
/// `preview: SharePreview("Report", image: Image("cover"), icon: Image(systemName: "doc"))` for how it looks when
/// people share it. Only an address can be a document, because a page cannot make other Swift types.
enum NavigationDocumentModifier: @unchecked Sendable {
    case navigationDocument(FyreAddressArgument)
    case previewedDocument(FyreAddressArgument, title: String, image: SwiftUI.Image?, icon: SwiftUI.Image?)
}

extension NavigationDocumentModifier: RuntimeViewModifier {
    static var baseName: String { "navigationDocument" }
    static var attributeReferences: [String] { ["0"] }

    init(syntax: ModifierCall) throws {
        let modifier = "NavigationDocumentModifier"
        try syntax.validateArguments(allowedLabels: ["preview"], maxUnlabeled: 1, modifier: modifier)
        guard let argument = syntax.unlabeledArgument(at: 0) else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "url")
        }
        guard let address = FyreAddressArgument(syntax: argument.expression) else {
            throw ModifierParseError.invalidArgumentValue(modifier: modifier, argument: "url", reason: FyreAddressArgument.expected)
        }
        guard let preview = syntax.argument(named: "preview") else {
            self = .navigationDocument(address)
            return
        }
        #if os(tvOS)
        throw ModifierParseError.invalidArgumentValue(modifier: modifier, argument: "preview", reason: "tvOS has no previews")
        #else
        guard case .call(let call) = preview.expression, call.callee.identifierName == "SharePreview",
              let title = call.unlabeledArgument(at: 0).flatMap({ String(syntax: $0.expression) })
        else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: modifier, argument: "preview", reason: "expected SharePreview(\"Title\", image:, icon:)"
            )
        }
        try call.validateArguments(allowedLabels: ["image", "icon"], maxUnlabeled: 1, modifier: modifier)
        self = .previewedDocument(
            address, title: title,
            image: try call.parseOptionalArgument(named: "image", modifier: modifier),
            icon: try call.parseOptionalArgument(named: "icon", modifier: modifier)
        )
        #endif
    }

    func body(content: Content) -> some View { NavigationDocumentBody(modifier: self, content: content) }
}

private struct NavigationDocumentBody<Content: View>: View {
    let modifier: NavigationDocumentModifier
    let content: Content

    @Environment(\.fyreContext) private var page

    var body: some View {
        switch modifier {
        case .navigationDocument(let address):
            if let url = address.url(in: page) { content.navigationDocument(url) } else { content }
        case .previewedDocument(let address, let title, let image, let icon):
            if let url = address.url(in: page) { previewed(url, title: title, image: image, icon: icon) } else { content }
        }
    }

    @ViewBuilder
    private func previewed(_ url: URL, title: String, image: SwiftUI.Image?, icon: SwiftUI.Image?) -> some View {
        #if os(tvOS)
        content.navigationDocument(url)
        #else
        if let image, let icon {
            content.navigationDocument(url, preview: SharePreview(title, image: image, icon: icon))
        } else if let image {
            content.navigationDocument(url, preview: SharePreview(title, image: image))
        } else if let icon {
            content.navigationDocument(url, preview: SharePreview(title, icon: icon))
        } else {
            content.navigationDocument(url, preview: SharePreview(title))
        }
        #endif
    }
}
