import SwiftUI
import FyreBridge

/// Lets the user move a file that the page has got. It needs `fyre.filePicker`.
///
/// `file` is the `id` of the file: `fileMover(isPresented: attr(moving), file: attr(draft), onCompletion: moved)`.
public enum FileMoverModifier: @unchecked Sendable {
    case fileMover(
        isPresented: NodeAttributeReference<Bool>,
        file: String?,
        onCompletion: String
    )
}

extension FileMoverModifier: RuntimeViewModifier {
    public static var baseName: String { "fileMover" }
    public static var attributeReferences: [String] { ["isPresented"] }

    public init(syntax: ModifierCall) throws {
        #if os(iOS) || os(macOS) || os(visionOS)
        try syntax.validateArguments(
            allowedLabels: ["isPresented", "file", "onCompletion"],
            maxUnlabeled: 0,
            modifier: "FileMoverModifier"
        )
        guard let isPresented = syntax.argument(named: "isPresented").flatMap({ NodeAttributeReference<Bool>(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "FileMoverModifier", argument: "isPresented")
        }
        self = .fileMover(
            isPresented: isPresented,
            file: try syntax.parseOptionalArgument(named: "file", modifier: "FileMoverModifier"),
            onCompletion: try syntax.argument(named: "onCompletion").map {
                try FyreEventName($0, modifier: "FileMoverModifier").rawValue
            } ?? "fileMoveCompleted"
        )
        #else
        throw ModifierParseError.noMatchingVariant(modifier: "FileMoverModifier", errors: [])
        #endif
    }

    public func body(content: Content) -> some View {
        #if os(iOS) || os(macOS) || os(visionOS)
        FileMoverModifierBody(modifier: self, content: content)
        #else
        content
        #endif
    }
}

#if os(iOS) || os(macOS) || os(visionOS)
private struct FileMoverModifierBody<Content: View>: View {
    let modifier: FileMoverModifier
    let content: Content

    private let target = FyreTransferTarget()

    var body: some View {
        if let element = target.element, element.allowsFileDialog(of: "fileMover") {
            switch modifier {
            case .fileMover(let isPresented, let id, let onCompletion):
                FyreStylePresentation(isPresented: element.isPresented(isPresented)) { binding, _ in
                    content.fileMover(isPresented: binding, file: id.flatMap { element.files[$0]?.url }) { result in
                        element.finishMove(of: id, to: try? result.get(), as: onCompletion)
                    }
                }
            }
        } else {
            content
        }
    }
}

extension FyreTransferElement {
    /// The page keeps the file under the same ID. `place` is `nil` if the file could not be moved.
    func finishMove(of id: String?, to place: URL?, as event: String) {
        if let id, let place { files[id] = try? FyreUserFile(place) }
        send(success: place != nil, as: event)
    }
}
#endif
