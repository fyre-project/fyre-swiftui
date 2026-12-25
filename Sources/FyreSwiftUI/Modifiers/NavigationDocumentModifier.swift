import SwiftUI

/// The document of a screen: `navigationDocument(URL(string: "https://fyre.dev"))`, with
/// `preview: SharePreview("Report", image: Image("cover"), icon: Image(systemName: "doc"))` for how it looks when
/// people share it. Only an address can be a document, because a page cannot make other Swift types.
public enum NavigationDocumentModifier: @unchecked Sendable {
    case navigationDocument(Foundation.URL)
    case previewedDocument(Foundation.URL, title: String, image: SwiftUI.Image?, icon: SwiftUI.Image?)
}

extension NavigationDocumentModifier: RuntimeViewModifier {
    public static var baseName: String { "navigationDocument" }

    public init(syntax: ModifierCall) throws {
        let modifier = "NavigationDocumentModifier"
        try syntax.validateArguments(allowedLabels: ["preview"], maxUnlabeled: 1, modifier: modifier)
        guard let url = syntax.unlabeledArgument(at: 0).flatMap({ Foundation.URL(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "url")
        }
        guard let preview = syntax.argument(named: "preview") else {
            self = .navigationDocument(url)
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
            url, title: title,
            image: try call.parseOptionalArgument(named: "image", modifier: modifier),
            icon: try call.parseOptionalArgument(named: "icon", modifier: modifier)
        )
        #endif
    }

    @ViewBuilder
    public func body(content: Content) -> some View {
        switch self {
        case .navigationDocument(let url):
            content.navigationDocument(url)
        case .previewedDocument(let url, let title, let image, let icon):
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
}
