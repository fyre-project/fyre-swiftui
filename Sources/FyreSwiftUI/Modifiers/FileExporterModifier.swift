import SwiftUI
import UniformTypeIdentifiers

/// Lets the user save a text of the page as a file. It needs `fyre.filePicker`.
///
/// A page writes `fileExporter(isPresented: attr(saving), item: attr(report), contentTypes: [.commaSeparatedText],
/// defaultFilename: "report.csv", onCompletion: saved)`, or `items: attr(reports)` with a JSON list for several
/// files. `onCancellation:` names an event for a dialog that the user closes without saving. For anything but a text, it
/// calls `fyre.files.save(…)`.
#if os(iOS) || os(macOS) || os(visionOS)
enum FileExporterModifier: @unchecked Sendable {
    case fileExporter(
        isPresented: NodeAttributeReference<Bool>,
        item: String?,
        contentTypes: [UTType],
        defaultFilename: String?,
        onCompletion: String,
        onCancellation: String?
    )
    case filesExporter(
        isPresented: NodeAttributeReference<Bool>,
        items: [String],
        contentTypes: [UTType],
        onCompletion: String,
        onCancellation: String?
    )
}

extension FileExporterModifier: RuntimeViewModifier {
    static var baseName: String { "fileExporter" }
    static var attributeReferences: [String] { ["isPresented"] }

    init(syntax: ModifierCall) throws {
        let modifier = "FileExporterModifier"
        // SwiftUI names several files only by their contents.
        let items = try syntax.texts(named: "items", modifier: modifier)
        let labels: Set<String> = items == nil ? ["item", "defaultFilename"] : ["items"]
        try syntax.validateArguments(
            allowedLabels: labels.union(["isPresented", "contentTypes", "onCompletion", "onCancellation"]),
            maxUnlabeled: 0,
            modifier: modifier
        )
        guard let isPresented = syntax.argument(named: "isPresented").flatMap({ NodeAttributeReference<Bool>(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "isPresented")
        }
        let contentTypes: [UTType] = try syntax.parseOptionalArgument(named: "contentTypes", modifier: modifier) ?? [.plainText]
        let onCompletion = try syntax.argument(named: "onCompletion").map {
            try FyreEventName($0, modifier: modifier).rawValue
        } ?? "fileExportCompleted"
        let onCancellation = try syntax.argument(named: "onCancellation").map {
            try FyreEventName($0, modifier: modifier).rawValue
        }
        if let items {
            self = .filesExporter(
                isPresented: isPresented, items: items, contentTypes: contentTypes, onCompletion: onCompletion,
                onCancellation: onCancellation
            )
            return
        }
        self = .fileExporter(
            isPresented: isPresented,
            item: try syntax.parseOptionalArgument(named: "item", modifier: modifier),
            contentTypes: contentTypes,
            defaultFilename: try syntax.parseOptionalArgument(named: "defaultFilename", modifier: modifier),
            onCompletion: onCompletion,
            onCancellation: onCancellation
        )
    }

    func body(content: Content) -> some View {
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
            case .fileExporter(let isPresented, let item, let contentTypes, let defaultFilename, let onCompletion, let onCancel):
                FyreStylePresentation(isPresented: element.isPresented(isPresented)) { binding, _ in
                    content.fileExporter(
                        isPresented: binding,
                        document: item.map(element.savedDocument),
                        contentTypes: contentTypes,
                        defaultFilename: defaultFilename.map {
                            FyreFileName($0, type: contentTypes.first, in: element.session.appLocale).text
                        }
                    ) { result in
                        element.send(success: (try? result.get()) != nil, as: onCompletion)
                    } onCancellation: {
                        element.sendCancellation(as: onCancel)
                    }
                }
            case .filesExporter(let isPresented, let items, let contentTypes, let onCompletion, let onCancel):
                FyreStylePresentation(isPresented: element.isPresented(isPresented)) { binding, _ in
                    content.fileExporter(
                        isPresented: binding,
                        documents: items.map(element.savedDocument),
                        contentTypes: contentTypes
                    ) { result in
                        element.send(success: (try? result.get()) != nil, as: onCompletion)
                    } onCancellation: {
                        element.sendCancellation(as: onCancel)
                    }
                }
            }
        } else {
            content
        }
    }
}

private extension FyreTransferElement {
    func savedDocument(_ text: String) -> FyreSavedDocument {
        FyreSavedDocument(text, from: FyreControlHelpers.pageURL(of: node, in: session) ?? URL(string: "about:blank")!)
    }
}
#endif
