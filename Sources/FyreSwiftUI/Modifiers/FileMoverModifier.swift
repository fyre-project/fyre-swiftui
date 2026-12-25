import SwiftUI
import FyreBridge

/// Lets the user move a file that the page has got. It needs `fyre.filePicker`.
///
/// `file` is the `id` of the file: `fileMover(isPresented: attr(moving), file: attr(draft), onCompletion: moved)`.
/// For several files, `files` is a list of IDs, or a JSON list in an attribute: `files: attr(drafts)`.
public enum FileMoverModifier: @unchecked Sendable {
    case fileMover(
        isPresented: NodeAttributeReference<Bool>,
        file: String?,
        onCompletion: String
    )
    case filesMover(
        isPresented: NodeAttributeReference<Bool>,
        files: [String],
        onCompletion: String
    )
}

extension FileMoverModifier: RuntimeViewModifier {
    public static var baseName: String { "fileMover" }
    public static var attributeReferences: [String] { ["isPresented"] }

    public init(syntax: ModifierCall) throws {
        #if os(iOS) || os(macOS) || os(visionOS)
        let modifier = "FileMoverModifier"
        try syntax.validateArguments(
            allowedLabels: ["isPresented", "file", "files", "onCompletion"],
            maxUnlabeled: 0,
            modifier: modifier
        )
        guard let isPresented = syntax.argument(named: "isPresented").flatMap({ NodeAttributeReference<Bool>(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "isPresented")
        }
        let onCompletion = try syntax.argument(named: "onCompletion").map {
            try FyreEventName($0, modifier: modifier).rawValue
        } ?? "fileMoveCompleted"
        guard let files = try syntax.texts(named: "files", modifier: modifier) else {
            let file: String? = try syntax.parseOptionalArgument(named: "file", modifier: modifier)
            self = .fileMover(isPresented: isPresented, file: file, onCompletion: onCompletion)
            return
        }
        guard syntax.argument(named: "file") == nil else {
            throw ModifierParseError.invalidArgumentValue(modifier: modifier, argument: "files", reason: "give `file` or `files`")
        }
        self = .filesMover(isPresented: isPresented, files: files, onCompletion: onCompletion)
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
extension ModifierCall {
    /// A list of texts, written in the style or as JSON in an attribute. `nil` without this argument.
    func texts(named label: String, modifier: String) throws -> [String]? {
        guard let expression = argument(named: label)?.expression else { return nil }
        if expression.isNil { return [] }
        if let texts = [String](syntax: expression) { return texts }
        if case .string(let json, _) = expression, let texts = try? FyrePageJSON.decode([String].self, from: json) {
            return texts
        }
        throw ModifierParseError.invalidArgumentValue(modifier: modifier, argument: label, reason: "expected a list of texts")
    }
}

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
            case .filesMover(let isPresented, let ids, let onCompletion):
                FyreStylePresentation(isPresented: element.isPresented(isPresented)) { binding, _ in
                    let found = ids.compactMap { id in element.files[id]?.url.map { (id: id, url: $0) } }
                    content.fileMover(isPresented: binding, files: found.map(\.url)) { result in
                        element.finishMoves(of: found.map(\.id), to: try? result.get(), as: onCompletion)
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

    /// The same for several files. A new place belongs to the file with its name, or else to the one in its position.
    func finishMoves(of ids: [String], to places: [URL]?, as event: String) {
        if let places, places.count == ids.count {
            for (index, id) in ids.enumerated() {
                let name = files[id]?.url?.lastPathComponent
                let place = places[index].lastPathComponent == name
                    ? places[index]
                    : places.first { $0.lastPathComponent == name } ?? places[index]
                files[id] = try? FyreUserFile(place)
            }
        }
        send(success: places != nil, as: event)
    }
}
#endif
