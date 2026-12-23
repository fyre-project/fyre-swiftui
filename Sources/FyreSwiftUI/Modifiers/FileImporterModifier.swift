import SwiftUI
import UniformTypeIdentifiers

/// Lets the user choose files, and gives them to the page. It needs `fyre.filePicker`.
///
/// A page writes `fileImporter(isPresented: attr(choosing), allowedContentTypes: [.pdf], onCompletion: chosen)`.
public enum FileImporterModifier: @unchecked Sendable {
    case fileImporter(
        isPresented: NodeAttributeReference<Bool>,
        allowedContentTypes: [UTType],
        allowsMultipleSelection: Bool,
        onCompletion: String
    )
}

extension FileImporterModifier: RuntimeViewModifier {
    public static var baseName: String { "fileImporter" }
    public static var attributeReferences: [String] { ["isPresented"] }

    public init(syntax: ModifierCall) throws {
        #if os(iOS) || os(macOS) || os(visionOS)
        let modifier = "FileImporterModifier"
        try syntax.validateArguments(
            allowedLabels: ["isPresented", "allowedContentTypes", "allowsMultipleSelection", "onCompletion"],
            maxUnlabeled: 0,
            modifier: modifier
        )
        guard let isPresented = syntax.argument(named: "isPresented").flatMap({ NodeAttributeReference<Bool>(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "isPresented")
        }
        guard let allowedContentTypes = syntax.argument(named: "allowedContentTypes").flatMap({ [UTType](syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "allowedContentTypes")
        }
        self = .fileImporter(
            isPresented: isPresented,
            allowedContentTypes: allowedContentTypes,
            allowsMultipleSelection: try syntax.parseOptionalArgument(named: "allowsMultipleSelection", modifier: modifier) ?? false,
            onCompletion: try syntax.argument(named: "onCompletion").map {
                try FyreEventName($0, modifier: modifier).rawValue
            } ?? "fileImportCompleted"
        )
        #else
        throw ModifierParseError.noMatchingVariant(modifier: "FileImporterModifier", errors: [])
        #endif
    }

    public func body(content: Content) -> some View {
        #if os(iOS) || os(macOS) || os(visionOS)
        FileImporterModifierBody(modifier: self, content: content)
        #else
        content
        #endif
    }
}

#if os(iOS) || os(macOS) || os(visionOS)
private struct FileImporterModifierBody<Content: View>: View {
    let modifier: FileImporterModifier
    let content: Content

    private let target = FyreTransferTarget()

    var body: some View {
        if let element = target.element, element.allowsFileDialog(of: "fileImporter") {
            switch modifier {
            case .fileImporter(let isPresented, let allowedContentTypes, let allowsMultipleSelection, let onCompletion):
                FyreStylePresentation(isPresented: element.isPresented(isPresented)) { binding, _ in
                    content.fileImporter(
                        isPresented: binding,
                        allowedContentTypes: allowedContentTypes,
                        allowsMultipleSelection: allowsMultipleSelection
                    ) { result in
                        let files = (try? result.get())?.compactMap(FyreUserFile.init).map(element.files.add)
                        element.send(FyreTransferDetail(files: files ?? [], success: files != nil), as: onCompletion)
                    }
                }
            }
        } else {
            content
        }
    }
}
#endif
