#if os(macOS)
import SwiftUI
import UniformTypeIdentifiers

/// Gives the page the files and texts on the clipboard when the user chooses Paste in the Edit menu.
///
/// A page writes `onPasteCommand(of: [.image, .url], perform: pasted)`. The element or something inside of it needs the
/// keyboard focus.
enum OnPasteCommandModifier: Sendable {
    case onPasteCommand(of: [UTType], perform: String)
}

extension OnPasteCommandModifier: RuntimeViewModifier {
    static var baseName: String { "onPasteCommand" }

    init(syntax: ModifierCall) throws {
        let modifier = "OnPasteCommandModifier"
        try syntax.validateArguments(allowedLabels: ["of", "perform"], modifier: modifier)
        self = .onPasteCommand(
            of: try syntax.contentTypes(named: "of", modifier: modifier),
            perform: try syntax.argument(named: "perform").map {
                try FyreEventName($0, modifier: modifier).rawValue
            } ?? "itemPaste"
        )
    }

    func body(content: Content) -> some View {
        switch self {
        case .onPasteCommand(let types, let perform):
            OnPasteCommandBody(types: types, event: perform, content: content)
        }
    }
}

/// Takes a paste, for `onPasteCommand` and `pasteDestination`.
struct OnPasteCommandBody<Content: View>: View {
    /// `nil` stands for everything that a page can get.
    let types: [UTType]?
    let event: String
    let content: Content

    private let target = FyreTransferTarget()

    var body: some View {
        let element = target.element
        content.onPasteCommand(of: types ?? element?.readableTypes ?? []) { providers in
            element?.receive(providers.map { [$0] }, as: event)
        }
    }
}
#endif
