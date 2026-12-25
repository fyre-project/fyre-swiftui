import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers
import FyreBridge

/// One thing that the user has dropped, pasted or picked.
enum FyreTransferItem: Transferable {
    case file(FyreUserFile)
    case text(String)
    /// Or a file that nobody can read. The page gets nothing of it.
    case folder

    private enum Mismatch: Error {
        case webAddress, copy
    }

    /// The first one that fits counts. After an error, the next one has its turn.
    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation { (address: URL) in
            guard address.isFileURL else { throw Mismatch.webAddress }
            return (try? FyreUserFile(address)).map(Self.file) ?? .folder
        }
        // Other apps offer a text also as a file, and a picture from a website also as its address.
        ProxyRepresentation { (text: String) in Self.text(text) }
        FileRepresentation(importedContentType: .content, shouldAttemptToOpenInPlace: true, importing: Self.original)
        FileRepresentation(importedContentType: .content, importing: Self.copy)
        ProxyRepresentation { (address: URL) in address.isFileURL ? .folder : Self.text(address.absoluteString) }
        FileRepresentation(importedContentType: .data, shouldAttemptToOpenInPlace: true, importing: Self.original)
        FileRepresentation(importedContentType: .data, importing: Self.copy)
    }

    private static func original(_ received: ReceivedTransferredFile) throws -> Self {
        // The system removes a copy while this still runs. But for the next one, it keeps the copy until the end.
        guard received.isOriginalFile else { throw Mismatch.copy }
        return try FyreUserFile(received.file).map(Self.file) ?? .folder
    }

    private static func copy(_ received: ReceivedTransferredFile) throws -> Self {
        .file(try FyreUserFile(copyOf: received.file))
    }

    /// Starts to load at once, because the system only allows it during the drop. Of the providers for one item, the
    /// first that works counts. Leaves out what cannot be read.
    static func load(_ items: [[NSItemProvider]]) -> Task<[Self], Never> {
        let loading = items.map { providers in
            providers.map { provider in
                let (loaded, continuation) = AsyncStream.makeStream(of: Self.self)
                _ = provider.loadTransferable(type: Self.self) { result in
                    if let item = try? result.get() { continuation.yield(item) }
                    continuation.finish()
                }
                return loaded
            }
        }
        return Task {
            var results: [Self] = []
            for item in loading {
                for loaded in item {
                    guard let result = await loaded.first(where: { _ in true }) else { continue }
                    results.append(result)
                    break
                }
            }
            return results
        }
    }
}

/// What a page hears when the user has dropped, pasted or chosen something (client-spec 8.2).
struct FyreTransferDetail: Encodable {
    struct Location: Encodable {
        let x, y: Double

        init(_ point: CGPoint) {
            x = point.x.isFinite ? point.x : 0
            y = point.y.isFinite ? point.y : 0
        }
    }

    var files: [FyreFileRecord] = []
    var text: [String] = []
    /// Where the user has dropped it.
    var location: Location?
    /// The row in front of which the user has dropped it.
    var index: Int?
    /// The attribute that a `photosPicker` names, and what it should be now.
    var attribute: String?
    var value: FyrePhotoSelection?
    /// Whether a `fileImporter` or a `photosPicker` has done its work.
    var success: Bool?
}

/// The photos that an attribute names: the `id` of one, or a list of them.
struct FyrePhotoSelection: Encodable, Equatable {
    let ids: [String]
    let isList: Bool

    init(ids: [String], isList: Bool) {
        self.ids = ids
        self.isList = isList
    }

    /// Reads an attribute. With `isList`, it is a list even if it does not look like one.
    init(_ text: String, isList: Bool) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("[") {
            self.init(ids: (try? FyrePageJSON.decode([String].self, from: text)) ?? [], isList: true)
        } else {
            self.init(ids: text.isEmpty ? [] : [text], isList: isList)
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        if isList { try container.encode(ids) } else { try container.encode(ids.first) }
    }
}

/// The element whose modifier takes what the user drops, pastes or chooses.
@MainActor
struct FyreTransferTarget: DynamicProperty {
    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    /// Read it in `body`, so that a closure holds the element and does not read the environment later.
    var element: FyreTransferElement? { (node ?? fyreContext.node).flatMap(element) }

    /// The same for a control, which knows its element.
    func element(for node: FyreNode) -> FyreTransferElement? {
        guard let session = session ?? fyreContext.session else { return nil }
        return FyreTransferElement(node: node, session: session, isFrozen: isFrozenSnapshot || fyreContext.isFrozenSnapshot)
    }
}

@MainActor
struct FyreTransferElement {
    let node: FyreNode
    let session: FyreTabSession
    /// The files of the page with this element.
    let files: FyrePageFiles
    /// Whether nobody can use the page now, because another one covers it. Then it hears of nothing.
    let isFrozen: Bool

    init(node: FyreNode, session: FyreTabSession, isFrozen: Bool = false) {
        self.node = node
        self.session = session
        self.isFrozen = isFrozen
        files = session.files(ofPageWith: node)
    }

    /// Whether the element's dialog for files is open.
    func isPresented(_ reference: NodeAttributeReference<Bool>) -> Binding<Bool> {
        isFrozen ? .constant(false) : reference.presentationBinding(node: node, session: session)
    }

    /// Whether the pages of this app can have files. If not, they only get texts.
    private var allowsFiles: Bool {
        session.engine.registry.capability(for: FyreCapabilityID.files) != nil
    }

    var readableTypes: [UTType] { allowsFiles ? [.data] : [.utf8PlainText, .url] }

    #if os(macOS)
    /// What a page can get from a service or a camera nearby. For these, SwiftUI only knows a type by its own name.
    var typesFromServices: [UTType] {
        let files = [UTType.fileURL, .pdf] + NSImage.imageTypes.compactMap { UTType($0) }
        return [.utf8PlainText, .url] + (allowsFiles ? files : [])
    }
    #endif

    /// Tells the page what the user has dropped or pasted. Returns `false` if there is nothing in it for the page.
    @discardableResult
    func receive(
        _ items: [FyreTransferItem],
        as event: String,
        adding detail: FyreTransferDetail = FyreTransferDetail()
    ) -> Bool {
        var detail = detail
        for item in items {
            switch item {
            case .file(let file) where allowsFiles: detail.files.append(files.add(file))
            case .text(let text): detail.text.append(text)
            case .file, .folder: break
            }
        }
        guard !detail.files.isEmpty || !detail.text.isEmpty else { return false }
        send(detail, as: event)
        return true
    }

    /// The same for something that still has to load. An item can have several providers.
    @discardableResult
    func receive(
        _ items: [[NSItemProvider]],
        as event: String,
        adding detail: FyreTransferDetail = FyreTransferDetail()
    ) -> Bool {
        let isUseful = items.joined().contains { provider in
            // The address of a file is also an address.
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) { return allowsFiles }
            return readableTypes.contains { provider.hasItemConformingToTypeIdentifier($0.identifier) }
        }
        guard !isFrozen, isUseful else { return false }
        let loading = FyreTransferItem.load(items)
        Task { receive(await loading.value, as: event, adding: detail) }
        return true
    }

    /// Tells the page which files the user has chosen in a dialog. If nobody can read one of them, it gets none.
    func receive(_ result: Result<[URL], any Error>, as event: String) {
        let records = (try? result.get()).flatMap(files.add)
        send(FyreTransferDetail(files: records ?? [], success: records != nil), as: event)
    }

    /// Hands out what the page offers, and tells the page. `nil` if there is nothing.
    func offer(_ payloads: [FyreTransferPayload], as event: String) -> (() -> [NSItemProvider])? {
        if isFrozen || payloads.isEmpty { return nil }
        return {
            session.dispatchCustomEvent(node.id, name: event, detailJSON: "{}", isFromUser: true, isPress: false)
            return payloads.map(\.itemProvider)
        }
    }

    func send(_ detail: FyreTransferDetail, as event: String) {
        // The tab can have gone on to another page in the meantime, which must not hear of it.
        guard !isFrozen, session.pageFiles === files, let json = try? FyrePageJSON.text(detail) else { return }
        // A wrong control has its files now.
        session.wrongValues.end()
        session.dispatchCustomEvent(node.id, name: event, detailJSON: json, isFromUser: true, isPress: false)
    }

    /// Tells the page that the user has closed a dialog for files without choosing.
    func sendCancellation(as event: String?) {
        guard let event, !isFrozen, session.pageFiles === files else { return }
        session.dispatchCustomEvent(node.id, name: event, detailJSON: "{}", isFromUser: true, isPress: false)
    }

    /// Tells the page whether a dialog has done its work. The error itself can name a folder.
    func send(success: Bool, as event: String) {
        guard !isFrozen, session.pageFiles === files else { return }
        session.dispatchCustomEvent(node.id, name: event, detail: ["success": success], isFromUser: true, isPress: false)
    }

    /// Whether a modifier or an element may open a dialog for files. That takes an app that has not left out the file picker.
    func allowsFileDialog(of name: String) -> Bool {
        if session.engine.registry.capability(for: FyreCapabilityID.filePicker) != nil { return true }
        FyreDiagnostics.emit(
            code: .call001,
            message: "\(name) does nothing, because the app has left out \(FyreCapabilityID.filePicker).",
            hint: "Register a FyreFilePickerProvider, or take \(name) out of the \(name.hasPrefix("<") ? "page" : "style").",
            node: node,
            session: session,
            dedupeKey: "file-dialog:\(node.id):\(name)",
            deferSessionRecord: true
        )
        return false
    }
}
