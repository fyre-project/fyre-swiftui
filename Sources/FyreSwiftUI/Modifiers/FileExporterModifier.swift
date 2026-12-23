import SwiftUI
import UniformTypeIdentifiers

/// Lets the user save a text of the page as a file. It needs `fyre.filePicker`.
///
/// A page writes `fileExporter(isPresented: attr(saving), item: attr(report), contentTypes: [.commaSeparatedText],
/// defaultFilename: "report.csv", onCompletion: saved)`. For anything but a text, it calls `fyre.files.save(…)`.
#if os(iOS) || os(macOS) || os(visionOS)
public enum FileExporterModifier: @unchecked Sendable {
    case fileExporter(
        isPresented: NodeAttributeReference<Bool>,
        item: String?,
        contentTypes: [UTType],
        defaultFilename: String?,
        onCompletion: String
    )
}

extension FileExporterModifier: RuntimeViewModifier {
    public static var baseName: String { "fileExporter" }
    public static var attributeReferences: [String] { ["isPresented"] }

    public init(syntax: ModifierCall) throws {
        let modifier = "FileExporterModifier"
        try syntax.validateArguments(
            allowedLabels: ["isPresented", "item", "contentTypes", "defaultFilename", "onCompletion"],
            maxUnlabeled: 0,
            modifier: modifier
        )
        guard let isPresented = syntax.argument(named: "isPresented").flatMap({ NodeAttributeReference<Bool>(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "isPresented")
        }
        self = .fileExporter(
            isPresented: isPresented,
            item: try syntax.parseOptionalArgument(named: "item", modifier: modifier),
            contentTypes: try syntax.parseOptionalArgument(named: "contentTypes", modifier: modifier) ?? [.plainText],
            defaultFilename: try syntax.parseOptionalArgument(named: "defaultFilename", modifier: modifier),
            onCompletion: try syntax.argument(named: "onCompletion").map {
                try FyreEventName($0, modifier: modifier).rawValue
            } ?? "fileExportCompleted"
        )
    }

    public func body(content: Content) -> some View {
        FileExporterModifierBody(modifier: self, content: content)
    }
}

private struct FileExporterModifierBody<Content: View>: View {
    let modifier: FileExporterModifier
    let content: Content

    private let target = FyreTransferTarget()

    var body: some View {
        if let element = target.element, element.allowsFileDialog(of: "fileExporter") {
            switch modifier {
            case .fileExporter(let isPresented, let item, let contentTypes, let defaultFilename, let onCompletion):
                FyreStylePresentation(isPresented: element.isPresented(isPresented)) { binding, _ in
                    content.fileExporter(
                        isPresented: binding,
                        document: item.map { FyreSavedDocument(data: Data($0.utf8)) },
                        contentTypes: contentTypes,
                        defaultFilename: defaultFilename.map(FyreUserFile.lastPart)
                    ) { result in
                        element.send(success: (try? result.get()) != nil, as: onCompletion)
                    }
                }
            }
        } else {
            content
        }
    }
}
#endif
