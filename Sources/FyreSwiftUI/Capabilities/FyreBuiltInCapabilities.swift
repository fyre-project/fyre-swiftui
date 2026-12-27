import Foundation
import Observation
import os
import SwiftUI
import UniformTypeIdentifiers
import FyreBridge
#if !os(tvOS)
import PhotosUI
#endif
#if os(macOS)
import AppKit
#elseif os(watchOS)
import WatchKit
#else
import UIKit
#endif

/// Whether the system has a clipboard and a share sheet. Apple TV and Apple Watch have none.
private let hasClipboardAndShareSheet: Bool = {
    #if os(iOS) || os(macOS) || os(visionOS)
    true
    #else
    false
    #endif
}()

// MARK: - Clipboard Capability

/// Scene-safe built-in clipboard provider backed by `NSPasteboard` (macOS) or `UIPasteboard` (iOS/visionOS).
///
/// Links zero privacy-sensitive frameworks.
final class FyreClipboardProvider: FyreClipboardCapability, Sendable {
    let capabilityID: String
    let isAvailable: Bool

    private let readHandler: @Sendable () async throws -> String?
    private let writeHandler: @Sendable (String) async -> Bool

    init(capabilityID: String = FyreCapabilityID.clipboard) {
        self.capabilityID = capabilityID
        self.isAvailable = hasClipboardAndShareSheet
        self.readHandler = {
            try await Self.systemReadString()
        }
        self.writeHandler = { value in
            await Self.systemWriteString(value)
        }
    }

    /// Creates a clipboard provider backed by custom closures (useful for deterministic unit tests
    /// that must not overwrite the developer's system clipboard).
    init(
        capabilityID: String = FyreCapabilityID.clipboard,
        read: @escaping @Sendable () async throws -> String?,
        write: @escaping @Sendable (String) async -> Bool
    ) {
        self.capabilityID = capabilityID
        self.isAvailable = true
        self.readHandler = read
        self.writeHandler = write
    }

    func readString() async throws -> String? {
        try await readHandler()
    }

    func writeString(_ value: String) async -> Bool {
        await writeHandler(value)
    }

    @MainActor
    private static func systemReadString() throws -> String? {
        #if os(macOS)
        return try text(on: .general)
        #elseif os(iOS) || os(visionOS)
        let pasteboard = UIPasteboard.general
        if let text = pasteboard.string { return text }
        if pasteboard.hasStrings { throw refusedPaste }
        return nil
        #else
        return nil
        #endif
    }

    #if os(macOS)
    static func text(on pasteboard: NSPasteboard) throws -> String? {
        if let text = pasteboard.string(forType: .string) { return text }
        if pasteboard.availableType(from: [.string]) != nil { throw refusedPaste }
        if #available(macOS 15.4, *), pasteboard.accessBehavior == .alwaysDeny { throw refusedPaste }
        return nil
    }
    #endif

    /// The system gives no reason. It only hands over nothing, although it says that there is a text.
    private static let refusedPaste = FyreCallError(.notAllowed, "The user or the system does not allow to read the clipboard.")

    @MainActor
    private static func systemWriteString(_ value: String) -> Bool {
        #if os(macOS)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        return pasteboard.setString(value, forType: .string)
        #elseif os(iOS) || os(visionOS)
        UIPasteboard.general.string = value
        return true
        #else
        return false
        #endif
    }
}

// MARK: - Haptics Capability

/// Normalized haptic feedback kinds accepted by ``FyreHapticsProvider``.
enum FyreHapticKind: String, Sendable, Equatable, CaseIterable {
    case light
    case medium
    case heavy
    case soft
    case rigid
    case success
    case warning
    case error
    case selection

    static func parse(_ raw: String) -> FyreHapticKind {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "light", "impact.light":
            return .light
        case "heavy", "impact.heavy":
            return .heavy
        case "soft", "impact.soft":
            return .soft
        case "rigid", "impact.rigid":
            return .rigid
        case "success", "notification.success":
            return .success
        case "warning", "notification.warning":
            return .warning
        case "error", "failure", "notification.error":
            return .error
        case "selection", "select", "click":
            return .selection
        default:
            return .medium
        }
    }
}

/// Built-in tactile feedback provider mapping string haptic tokens to native Apple haptics
/// (`UIImpactFeedbackGenerator` / `UINotificationFeedbackGenerator` on iOS, `NSHapticFeedbackManager`
/// on macOS, and `WKInterfaceDevice` on watchOS). An iPad, an Apple TV and an Apple Vision Pro have none.
final class FyreHapticsProvider: FyreHapticsCapability, Sendable {
    let capabilityID: String
    let isAvailable: Bool
    private let performHandler: @Sendable (FyreHapticKind) async -> Void

    @MainActor
    init(capabilityID: String = FyreCapabilityID.haptics) {
        self.capabilityID = capabilityID
        #if os(iOS)
        self.isAvailable = UIDevice.current.userInterfaceIdiom == .phone
        #elseif os(macOS) || os(watchOS)
        self.isAvailable = true
        #else
        self.isAvailable = false
        #endif
        self.performHandler = { kind in
            await Self.performSystemHaptic(kind)
        }
    }

    init(
        capabilityID: String = FyreCapabilityID.haptics,
        perform: @escaping @Sendable (FyreHapticKind) async -> Void
    ) {
        self.capabilityID = capabilityID
        self.isAvailable = true
        self.performHandler = perform
    }

    func trigger(kind: String) async {
        await performHandler(FyreHapticKind.parse(kind))
    }

    @MainActor
    private static func performSystemHaptic(_ kind: FyreHapticKind) {
        #if os(iOS)
        switch kind {
        case .light:
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        case .medium:
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        case .heavy:
            UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        case .soft:
            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        case .rigid:
            UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
        case .success:
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        case .warning:
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
        case .error:
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        case .selection:
            UISelectionFeedbackGenerator().selectionChanged()
        }
        #elseif os(macOS)
        let pattern: NSHapticFeedbackManager.FeedbackPattern
        switch kind {
        case .selection, .light, .soft:
            pattern = .alignment
        case .success, .warning, .error, .heavy, .rigid:
            pattern = .levelChange
        case .medium:
            pattern = .generic
        }
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .default)
        #elseif os(watchOS)
        let wkType: WKHapticType
        switch kind {
        case .success:
            wkType = .success
        case .warning:
            wkType = .notification
        case .error:
            wkType = .failure
        case .selection, .light, .soft:
            wkType = .click
        case .medium, .heavy, .rigid:
            wkType = .directionUp
        }
        WKInterfaceDevice.current().play(wkType)
        #else
        _ = kind
        #endif
    }
}

// MARK: - Dialogs for Files

/// A dialog that a page wants to show.
struct FyreFilePickerRequest: Identifiable, Sendable {
    enum Dialog: Sendable {
        case files([UTType], multiple: Bool)
        case photos([UTType], multiple: Bool)
        /// Saves a copy of this file.
        case save(URL)
    }

    enum Answer: Sendable {
        /// The files that the user has chosen, or the one that is saved now.
        case files([URL])
        #if !os(tvOS)
        case photos([PhotosPickerItem])
        #endif
        case cancelled
    }

    let id = UUID()
    /// The tab of the page.
    let tabID: FyreTabID
    let dialog: Dialog
}

/// Shows the file picker, the photo picker and the save dialog for the pages, one after the other.
@Observable
@MainActor
final class FyreFilePickerCoordinator {
    @ObservationIgnored private let _$observationRegistrar = FyreObservationRegistrar()

    private struct QueuedEntry {
        let request: FyreFilePickerRequest
        let continuation: CheckedContinuation<FyreFilePickerRequest.Answer, any Error>
    }

    private(set) var activeRequest: FyreFilePickerRequest?

    /// Brief settle delay between clearing an active `.fileImporter` request and promoting
    /// the next queued request so SwiftUI observes `isPresented` transition `true -> false -> true`.
    @ObservationIgnored
    var promotionDelay: Duration = .milliseconds(50)

    @ObservationIgnored
    private var activeContinuation: CheckedContinuation<FyreFilePickerRequest.Answer, any Error>?

    @ObservationIgnored
    private var pendingQueue: [QueuedEntry] = []

    /// Number of requests waiting for the active one to finish.
    var queuedRequestCount: Int { pendingQueue.count }

    @ObservationIgnored
    private var promotionTask: Task<Void, Never>?

    @ObservationIgnored
    private var isInvalidated: Bool = false

    /// Parses HTML `accept` tokens (`"image/*"`, `".pdf"`, `"text/plain"`, comma-separated)
    /// into Apple `UTType` filters, defaulting to `[.item]` when empty or unrecognized.
    static func resolveContentTypes(from accept: [String]) -> [UTType] {
        var resolved: [UTType] = []
        var seen: Set<UTType> = []

        func appendUnique(_ type: UTType) {
            if seen.insert(type).inserted {
                resolved.append(type)
            }
        }

        for rawEntry in accept {
            for part in rawEntry.split(separator: ",") {
                let token = part.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard !token.isEmpty else { continue }
                if token == "*" || token == "*/*" {
                    appendUnique(.item)
                } else if token == "image/*" {
                    appendUnique(.image)
                } else if token == "video/*" {
                    appendUnique(.movie)
                    appendUnique(.video)
                } else if token == "audio/*" {
                    appendUnique(.audio)
                } else if token == "text/*" {
                    appendUnique(.text)
                } else if token.hasPrefix(".") {
                    let ext = String(token.dropFirst())
                    if !ext.isEmpty, let utType = UTType(filenameExtension: ext) {
                        appendUnique(utType)
                    }
                } else if token.contains("/") {
                    if let utType = UTType(mimeType: token) {
                        appendUnique(utType)
                    }
                } else if let utType = UTType(filenameExtension: token) {
                    appendUnique(utType)
                }
            }
        }

        return resolved.isEmpty ? [.item] : resolved
    }

    /// Shows a dialog in the window of a tab, and waits for the user.
    func show(
        _ dialog: FyreFilePickerRequest.Dialog,
        in tabID: FyreTabID
    ) async throws -> FyreFilePickerRequest.Answer {
        #if os(tvOS)
        return .cancelled
        #else
        guard !isInvalidated, !Task.isCancelled else { return .cancelled }
        let request = FyreFilePickerRequest(tabID: tabID, dialog: dialog)

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if isInvalidated || Task.isCancelled {
                    continuation.resume(returning: .cancelled)
                    return
                }
                if activeRequest == nil && promotionTask == nil && pendingQueue.isEmpty {
                    activeRequest = request
                    activeContinuation = continuation
                } else {
                    pendingQueue.append(QueuedEntry(request: request, continuation: continuation))
                    if activeRequest == nil && promotionTask == nil {
                        schedulePromotionIfNeeded()
                    }
                }
            }
        } onCancel: { [weak self] in
            Task { @MainActor in
                self?.cancelRequest(id: request.id)
            }
        }
        #endif
    }

    /// Completes the active file-picker request matching `requestID` and schedules promotion
    /// of the next queued request on a subsequent MainActor turn so SwiftUI observes `isPresented`
    /// transition `true -> false -> true`.
    func completeRequest(id requestID: UUID, with result: Result<FyreFilePickerRequest.Answer, any Error>) {
        guard activeRequest?.id == requestID else { return }
        let continuation = activeContinuation
        activeRequest = nil
        activeContinuation = nil
        switch result {
        case .success(let answer):
            continuation?.resume(returning: answer)
        case .failure(let error):
            // The page does not get the error itself, which can name the file.
            FyreLoggers.engine.warning("A dialog for files failed: \(error.localizedDescription, privacy: .private)")
            continuation?.resume(throwing: FyreCallError(.operation, "The dialog failed."))
        }
        schedulePromotionIfNeeded()
    }

    /// Closes the dialog of a request, or takes the request out of the queue.
    func cancelRequest(id requestID: UUID) {
        if activeRequest?.id == requestID {
            completeRequest(id: requestID, with: .success(.cancelled))
            return
        }
        if let idx = pendingQueue.firstIndex(where: { $0.request.id == requestID }) {
            let removed = pendingQueue.remove(at: idx)
            if pendingQueue.isEmpty {
                promotionTask?.cancel()
                promotionTask = nil
            }
            removed.continuation.resume(returning: .cancelled)
        }
    }

    /// Cancels all active and pending requests (called on engine shutdown).
    func cancelAll() {
        isInvalidated = true
        promotionTask?.cancel()
        promotionTask = nil
        let activeCont = activeContinuation
        activeRequest = nil
        activeContinuation = nil
        let queued = pendingQueue
        pendingQueue.removeAll()

        activeCont?.resume(returning: .cancelled)
        for item in queued {
            item.continuation.resume(returning: .cancelled)
        }
    }

    /// Re-enables the coordinator after a prior shutdown/restart cycle.
    func resetForRestart() {
        isInvalidated = false
    }

    private func schedulePromotionIfNeeded() {
        guard !isInvalidated, activeRequest == nil, !pendingQueue.isEmpty else { return }
        promotionTask?.cancel()
        let delay = promotionDelay
        promotionTask = Task { @MainActor [weak self] in
            if delay > .zero {
                try? await Task.sleep(for: delay)
            } else {
                await Task.yield()
            }
            guard !Task.isCancelled,
                  let self,
                  !self.isInvalidated,
                  self.activeRequest == nil,
                  !self.pendingQueue.isEmpty
            else {
                return
            }
            self.promotionTask = nil
            let next = self.pendingQueue.removeFirst()
            self.activeRequest = next.request
            self.activeContinuation = next.continuation
        }
    }
}

/// Built-in file and photo picker, which SwiftUI shows in the `FyreView` of the page that calls. An Apple Watch only has
/// photos, and an Apple TV neither.
struct FyreFilePickerProvider: FyreCustomCapability {
    private enum Source: String, Decodable {
        case files, photos
    }

    private struct Argument: Decodable {
        let accept: [String]?
        let multiple: Bool?
        let source: Source?
    }

    private struct PickedFiles: Encodable {
        var files: [FyreFileRecord] = []
        var cancelled = false
    }

    let capabilityID = FyreCapabilityID.filePicker
    var isAvailable: Bool {
        #if os(tvOS)
        false
        #else
        true
        #endif
    }

    init() {}

    func respond(to call: FyrePageCall) async throws -> (any Encodable)? {
        guard call.method == "pick" else {
            throw FyreCallError(.notFound, "'\(capabilityID)' has no method '\(call.method)'.")
        }
        let argument = try call.argument(as: Argument.self)
        #if os(watchOS)
        guard argument.source == .photos else {
            throw FyreCallError(.notFound, "An Apple Watch has no files to pick, only photos.")
        }
        #endif
        let types = FyreFilePickerCoordinator.resolveContentTypes(from: argument.accept ?? [])
        let multiple = argument.multiple ?? false
        // While the dialog is open, the tab can go on to another page. The files are not for that one.
        let pageFiles = call.session.pageFiles
        let answer = try await call.session.engine.filePickerCoordinator.show(
            argument.source == .photos ? .photos(types, multiple: multiple) : .files(types, multiple: multiple),
            in: call.session.id
        )
        switch answer {
        case .files(let addresses):
            guard let files = pageFiles.add(addresses) else { throw FyreCallError(.operation, "A file cannot be read.") }
            return PickedFiles(files: files)
        #if !os(tvOS)
        case .photos(let photos):
            guard let files = await pageFiles.load(photos) else {
                throw FyreCallError(.operation, "A photo could not be loaded.")
            }
            return PickedFiles(files: files.map(pageFiles.add))
        #endif
        case .cancelled:
            return PickedFiles(cancelled: true)
        }
    }
}

#if os(iOS) || os(visionOS)
/// A file that SwiftUI's `fileExporter` copies. That does not need it in the memory.
struct FyreSavedFile: FileDocument {
    static let readableContentTypes: [UTType] = [.data]

    let address: URL

    init(address: URL) {
        self.address = address
    }

    init(configuration: ReadConfiguration) throws {
        throw CocoaError(.featureUnsupported)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        try FileWrapper(url: address)
    }
}
#endif

#if os(iOS) || os(macOS) || os(visionOS)
/// A text of a page that SwiftUI's `fileExporter` writes.
struct FyreSavedDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.data]

    let text: String
    let page: URL

    init(_ text: String, from page: URL) {
        (self.text, self.page) = (text, page)
    }

    init(configuration: ReadConfiguration) throws {
        throw CocoaError(.featureUnsupported)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        let file = FileWrapper(regularFileWithContents: Data(text.utf8))
        #if os(macOS)
        file.fileAttributes = try FyreFileMark.attributes(from: page)
        #endif
        return file
    }
}
#endif

/// Shows the dialogs of ``FyreFilePickerCoordinator`` in front of a tab.
@MainActor
struct FyreFilePickerPresenter: ViewModifier {
    let coordinator: FyreFilePickerCoordinator
    /// `nil` while something else of the tab is in front, such as a sheet or another `FyreView`.
    let tabID: FyreTabID?

    #if !os(tvOS)
    /// SwiftUI sets these to `false` before it says what the user did, so that must not end the request.
    @State private var picksFiles = false
    @State private var picksPhotos = false
    @State private var saves = false

    @State private var photos: [PhotosPickerItem] = []

    func body(content: Content) -> some View {
        let request = coordinator.activeRequest.flatMap { $0.tabID == tabID ? $0 : nil }
        content
            .background { photoPicker(for: request) }
            #if !os(watchOS)
            .background { filePicker(for: request) }
            .background { saveDialog(for: request) }
            #endif
            .onEveryChange(of: request?.id, initial: true) {
                if case .files = request?.dialog { picksFiles = true } else { picksFiles = false }
                if case .photos = request?.dialog { picksPhotos = true } else { picksPhotos = false }
                if case .save = request?.dialog { saves = true } else { saves = false }
            }
    }

    #if !os(watchOS)
    private func filePicker(for request: FyreFilePickerRequest?) -> some View {
        var types: [UTType] = [.item]
        var allowsSeveral = false
        if case .files(let accepted, let multiple) = request?.dialog { (types, allowsSeveral) = (accepted, multiple) }
        return SwiftUI.Color.clear.fileImporter(
            isPresented: $picksFiles,
            allowedContentTypes: types,
            allowsMultipleSelection: allowsSeveral
        ) { result in
            finish(request, with: result.map { .files($0) })
        } onCancellation: {
            finish(request, with: .success(.cancelled))
        }
    }
    #endif

    private func photoPicker(for request: FyreFilePickerRequest?) -> some View {
        var filter: PHPickerFilter?
        var allowsSeveral = false
        if case .photos(let types, let multiple) = request?.dialog {
            allowsSeveral = multiple
            if types.allSatisfy({ $0.conforms(to: .image) }) { filter = .images }
            #if !os(watchOS)
            if types.allSatisfy({ $0.conforms(to: .movie) }) { filter = .videos }
            #endif
        }
        return SwiftUI.Color.clear.photosPicker(
            isPresented: $picksPhotos,
            selection: $photos,
            maxSelectionCount: allowsSeveral ? nil : 1,
            matching: filter
        )
        .onEveryChange(of: picksPhotos) { _, isOpen in
            guard !isOpen else { return }
            finish(request, with: .success(photos.isEmpty ? .cancelled : .photos(photos)))
            photos = []
        }
    }

    #if !os(watchOS)
    private func saveDialog(for request: FyreFilePickerRequest?) -> some View {
        var file: URL?
        if case .save(let address) = request?.dialog { file = address }
        #if os(macOS)
        return FyreSaveDialog(file: file) { result in
            finish(request, with: result.map { place in place.map { .files([$0]) } ?? .cancelled })
        }
        .allowsHitTesting(false)
        #else
        return SwiftUI.Color.clear.fileExporter(
            isPresented: $saves,
            document: file.map(FyreSavedFile.init),
            contentTypes: [file.flatMap { UTType(filenameExtension: $0.pathExtension) } ?? .data],
            defaultFilename: file?.lastPathComponent
        ) { result in
            finish(request, with: result.map { .files([$0]) })
        } onCancellation: {
            finish(request, with: .success(.cancelled))
        }
        #endif
    }
    #endif

    private func finish(
        _ request: FyreFilePickerRequest?,
        with result: Result<FyreFilePickerRequest.Answer, any Error>
    ) {
        guard let request else { return }
        coordinator.completeRequest(id: request.id, with: result)
    }
    #else
    func body(content: Content) -> some View {
        content
    }
    #endif
}

// MARK: - Share Capability

/// Built-in system share sheet provider (`NSSharingServicePicker` on macOS, `UIActivityViewController`
/// on iOS/visionOS).
final class FyreShareProvider: FyreShareCapability, Sendable {
    let capabilityID: String
    let isAvailable: Bool
    private let shareHandler: @Sendable (String?, String?, URL?) async throws -> Bool

    init(capabilityID: String = FyreCapabilityID.share) {
        self.capabilityID = capabilityID
        self.isAvailable = hasClipboardAndShareSheet
        self.shareHandler = { title, text, url in
            try await Self.presentSystemShare(title: title, text: text, url: url)
        }
    }

    init(
        capabilityID: String = FyreCapabilityID.share,
        share: @escaping @Sendable (String?, String?, URL?) async throws -> Bool
    ) {
        self.capabilityID = capabilityID
        self.isAvailable = true
        self.shareHandler = share
    }

    func share(title: String?, text: String?, url: URL?) async throws -> Bool {
        try await shareHandler(title, text, url)
    }

    /// Assembles normalized non-empty share items from `title`, `text`, and `url`.
    /// Rejects any non-`http`/`https` URL (such as `file://` or `javascript:`).
    static func buildShareItems(title: String?, text: String?, url: URL?) -> [Any] {
        var items: [Any] = []
        let trimmedTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedText = text?.trimmingCharacters(in: .whitespacesAndNewlines)

        if let trimmedTitle, !trimmedTitle.isEmpty, let trimmedText, !trimmedText.isEmpty {
            items.append("\(trimmedTitle)\n\(trimmedText)")
        } else if let trimmedText, !trimmedText.isEmpty {
            items.append(trimmedText)
        } else if let trimmedTitle, !trimmedTitle.isEmpty {
            items.append(trimmedTitle)
        }

        if let url, let safeURL = FyreNode.sanitizedURL(from: url.absoluteString, context: .share) {
            items.append(safeURL)
        }
        return items
    }

    @MainActor
    private static func presentSystemShare(title: String?, text: String?, url: URL?) async throws -> Bool {
        let items = buildShareItems(title: title, text: text, url: url)
        let cannotOpen = FyreCallError(.operation, "The share sheet cannot open right now.")

        #if os(macOS)
        guard let window = NSApplication.shared.keyWindow ?? NSApplication.shared.mainWindow,
              window.isVisible,
              let contentView = window.contentView
        else {
            throw cannotOpen
        }
        let outcome = FyreShareOutcome()
        let picker = NSSharingServicePicker(items: items)
        picker.delegate = outcome
        let anchorRect = NSRect(
            x: contentView.bounds.midX,
            y: contentView.bounds.midY,
            width: 1,
            height: 1
        )
        return try await outcome.value {
            picker.show(relativeTo: anchorRect, of: contentView, preferredEdge: .minY)
        } close: {
            picker.close()
        }
        #elseif os(iOS) || os(visionOS)
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }),
              let rootVC = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController
                ?? scene.windows.first?.rootViewController
        else {
            throw cannotOpen
        }
        var presenter = rootVC
        while let next = presenter.presentedViewController {
            presenter = next
        }
        guard presenter.viewIfLoaded?.window != nil,
              !presenter.isBeingDismissed,
              !presenter.isBeingPresented
        else {
            throw cannotOpen
        }

        let outcome = FyreShareOutcome()
        let activityVC = UIActivityViewController(activityItems: items, applicationActivities: nil)
        if let popover = activityVC.popoverPresentationController {
            popover.sourceView = presenter.view
            popover.sourceRect = CGRect(
                x: presenter.view.bounds.midX,
                y: presenter.view.bounds.midY,
                width: 1,
                height: 1
            )
            popover.permittedArrowDirections = []
        }
        activityVC.completionWithItemsHandler = { _, completed, _, error in
            Task { @MainActor in
                outcome.finish(error: error, orShared: completed)
            }
        }
        return try await outcome.value {
            presenter.present(activityVC, animated: true) {
                // UIKit can refuse to present, and then never calls completionWithItemsHandler.
                if activityVC.presentingViewController == nil {
                    outcome.finish(.failure(cannotOpen))
                }
            }
            if presenter.presentedViewController !== activityVC && !activityVC.isBeingPresented {
                outcome.finish(.failure(cannotOpen))
            }
        } close: {
            activityVC.dismiss(animated: false)
        }
        #else
        throw cannotOpen
        #endif
    }
}

/// Waits until the system says what the user did with the share sheet.
@MainActor
final class FyreShareOutcome: NSObject {
    private var continuation: CheckedContinuation<Bool, any Error>?

    /// Whether the user has shared something. The sheet closes if nobody waits for it any more.
    func value(show: () -> Void, close: @escaping @MainActor () -> Void) async throws -> Bool {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                show()
            }
        } onCancel: {
            Task { @MainActor in
                guard self.continuation != nil else { return }
                close()
                self.finish(.success(false))
            }
        }
    }

    func finish(_ result: Result<Bool, any Error>) {
        continuation.take()?.resume(with: result)
    }

    func finish(error: (any Error)?, orShared shared: Bool) {
        if let error, (error as? CocoaError)?.code != .userCancelled {
            finish(.failure(error))
        } else {
            finish(.success(shared && error == nil))
        }
    }
}

#if os(macOS)
extension FyreShareOutcome: @MainActor NSSharingServicePickerDelegate, @MainActor NSSharingServiceDelegate {
    func sharingServicePicker(_ picker: NSSharingServicePicker, didChoose service: NSSharingService?) {
        // The user has closed the menu.
        if service == nil { finish(.success(false)) }
    }

    func sharingServicePicker(
        _ picker: NSSharingServicePicker,
        delegateFor service: NSSharingService
    ) -> (any NSSharingServiceDelegate)? {
        self
    }

    func sharingService(_ service: NSSharingService, didShareItems items: [Any]) {
        finish(.success(true))
    }

    func sharingService(_ service: NSSharingService, didFailToShareItems items: [Any], error: any Error) {
        finish(error: error, orShared: false)
    }
}
#endif

// MARK: - Standard Registry

extension FyreElementRegistry {
    /// Registers what needs no permission, where the platform has it.
    func registerBuiltInCapabilities() {
        registerCapability(FyreClipboardProvider())
        registerCapability(FyreHapticsProvider())
        registerCapability(FyreShareProvider())
        registerCapability(FyreFilePickerProvider())
    }
}
