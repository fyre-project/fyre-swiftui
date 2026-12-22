import Foundation
import Observation
import os
import SwiftUI
import UniformTypeIdentifiers
import FyreBridge
#if os(macOS)
import AppKit
#elseif canImport(UIKit) && !os(watchOS)
import UIKit
#elseif os(watchOS)
import WatchKit
#endif

// MARK: - Clipboard Capability

/// Scene-safe built-in clipboard provider backed by `NSPasteboard` (macOS) or `UIPasteboard` (iOS/visionOS).
///
/// Links zero privacy-sensitive frameworks and degrades cleanly to `nil`/`false` on tvOS and watchOS.
public final class FyreClipboardProvider: FyreClipboardCapability, Sendable {
    public let capabilityID: String

    private let readHandler: @Sendable () async -> String?
    private let writeHandler: @Sendable (String) async -> Bool

    public init(capabilityID: String = FyreCapabilityID.clipboard) {
        self.capabilityID = capabilityID
        self.readHandler = {
            await Self.systemReadString()
        }
        self.writeHandler = { value in
            await Self.systemWriteString(value)
        }
    }

    /// Creates a clipboard provider backed by custom closures (useful for deterministic unit tests
    /// that must not overwrite the developer's system clipboard).
    public init(
        capabilityID: String = FyreCapabilityID.clipboard,
        read: @escaping @Sendable () async -> String?,
        write: @escaping @Sendable (String) async -> Bool
    ) {
        self.capabilityID = capabilityID
        self.readHandler = read
        self.writeHandler = write
    }

    public func readString() async -> String? {
        await readHandler()
    }

    public func writeString(_ value: String) async -> Bool {
        await writeHandler(value)
    }

    @MainActor
    private static func systemReadString() -> String? {
        #if os(macOS)
        return NSPasteboard.general.string(forType: .string)
        #elseif os(iOS) || os(visionOS)
        return UIPasteboard.general.string
        #else
        return nil
        #endif
    }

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
public enum FyreHapticKind: String, Sendable, Equatable, CaseIterable {
    case light
    case medium
    case heavy
    case soft
    case rigid
    case success
    case warning
    case error
    case selection

    public static func parse(_ raw: String) -> FyreHapticKind {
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
/// on macOS, `WKInterfaceDevice` on watchOS, and clean no-ops on tvOS/visionOS).
public final class FyreHapticsProvider: FyreHapticsCapability, Sendable {
    public let capabilityID: String
    private let performHandler: @Sendable (FyreHapticKind) async -> Void

    public init(capabilityID: String = FyreCapabilityID.haptics) {
        self.capabilityID = capabilityID
        self.performHandler = { kind in
            await Self.performSystemHaptic(kind)
        }
    }

    public init(
        capabilityID: String = FyreCapabilityID.haptics,
        perform: @escaping @Sendable (FyreHapticKind) async -> Void
    ) {
        self.capabilityID = capabilityID
        self.performHandler = perform
    }

    public func trigger(kind: String) async {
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

// MARK: - File Picker Capability (.fileImporter Coordinator)

/// Pending file-import request queued by ``FyreFilePickerCoordinator`` for presentation
/// via SwiftUI `.fileImporter(...)` inside `FyreView`.
public struct FyreFilePickerRequest: Identifiable, Sendable {
    public let id: UUID
    public let allowedContentTypes: [UTType]
    public let allowsMultipleSelection: Bool

    public init(
        id: UUID = UUID(),
        allowedContentTypes: [UTType],
        allowsMultipleSelection: Bool
    ) {
        self.id = id
        self.allowedContentTypes = allowedContentTypes.isEmpty ? [.item] : allowedContentTypes
        self.allowsMultipleSelection = allowsMultipleSelection
    }
}

/// Coordinates `<input type="file">` requests between ``FyreFilePickerProvider`` and SwiftUI's
/// `.fileImporter` modifier in strict FIFO order with clean cancellation and teardown.
@Observable
@MainActor
public final class FyreFilePickerCoordinator {
    private struct QueuedEntry {
        let request: FyreFilePickerRequest
        let continuation: CheckedContinuation<[URL], Never>
    }

    public private(set) var activeRequest: FyreFilePickerRequest?

    /// Brief settle delay between clearing an active `.fileImporter` request and promoting
    /// the next queued request so SwiftUI observes `isPresented` transition `true -> false -> true`.
    @ObservationIgnored
    public var promotionDelay: Duration = .milliseconds(50)

    @ObservationIgnored
    private var activeContinuation: CheckedContinuation<[URL], Never>?

    @ObservationIgnored
    private var pendingQueue: [QueuedEntry] = []

    /// Number of requests waiting for the active one to finish.
    var queuedRequestCount: Int { pendingQueue.count }

    @ObservationIgnored
    private var promotionTask: Task<Void, Never>?

    @ObservationIgnored
    private var isInvalidated: Bool = false

    /// The picked files that the app has access to. The page can read them at any time, so they
    /// stay accessible until the engine stops.
    @ObservationIgnored
    private var accessibleFiles: [URL] = []

    public init() {}

    /// Parses HTML `accept` tokens (`"image/*"`, `".pdf"`, `"text/plain"`, comma-separated)
    /// into Apple `UTType` filters, defaulting to `[.item]` when empty or unrecognized.
    public static func resolveContentTypes(from accept: [String]) -> [UTType] {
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

    /// Enqueues a file-picker request and awaits user selection or cancellation.
    public func pickFiles(accept: [String], multiple: Bool) async -> [URL] {
        #if os(tvOS) || os(watchOS)
        return []
        #else
        guard !isInvalidated, !Task.isCancelled else { return [] }
        let request = FyreFilePickerRequest(
            allowedContentTypes: Self.resolveContentTypes(from: accept),
            allowsMultipleSelection: multiple
        )

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if isInvalidated || Task.isCancelled {
                    continuation.resume(returning: [])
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
    public func completeRequest(id requestID: UUID, urls: [URL]) {
        guard activeRequest?.id == requestID else { return }
        let continuation = activeContinuation
        activeRequest = nil
        activeContinuation = nil
        accessibleFiles += urls.filter { $0.startAccessingSecurityScopedResource() }
        continuation?.resume(returning: urls)
        schedulePromotionIfNeeded()
    }

    /// Cancels a specific active or queued request cleanly with `[]`.
    public func cancelRequest(id requestID: UUID) {
        if activeRequest?.id == requestID {
            completeRequest(id: requestID, urls: [])
            return
        }
        if let idx = pendingQueue.firstIndex(where: { $0.request.id == requestID }) {
            let removed = pendingQueue.remove(at: idx)
            if pendingQueue.isEmpty {
                promotionTask?.cancel()
                promotionTask = nil
            }
            removed.continuation.resume(returning: [])
        }
    }

    /// Cancels all active and pending requests and gives up access to the picked files
    /// (called on engine shutdown).
    public func cancelAll() {
        isInvalidated = true
        promotionTask?.cancel()
        promotionTask = nil
        let activeCont = activeContinuation
        activeRequest = nil
        activeContinuation = nil
        let queued = pendingQueue
        pendingQueue.removeAll()

        activeCont?.resume(returning: [])
        for item in queued {
            item.continuation.resume(returning: [])
        }

        for file in accessibleFiles {
            file.stopAccessingSecurityScopedResource()
        }
        accessibleFiles.removeAll()
    }

    /// Re-enables the coordinator after a prior shutdown/restart cycle.
    public func resetForRestart() {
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

/// Built-in ``FyreFilePickerCapability`` backed by ``FyreFilePickerCoordinator`` and SwiftUI `.fileImporter`.
public final class FyreFilePickerProvider: FyreFilePickerCapability, Sendable {
    public let capabilityID: String
    private let coordinator: FyreFilePickerCoordinator

    public init(
        coordinator: FyreFilePickerCoordinator,
        capabilityID: String = FyreCapabilityID.filePicker
    ) {
        self.capabilityID = capabilityID
        self.coordinator = coordinator
    }

    public func pickFiles(accept: [String], multiple: Bool) async -> [URL] {
        await coordinator.pickFiles(accept: accept, multiple: multiple)
    }
}

/// Presents native `.fileImporter` dialogs driven by ``FyreFilePickerCoordinator`` inside `FyreView`.
@MainActor
struct FyreFilePickerPresenter: ViewModifier {
    let coordinator: FyreFilePickerCoordinator

    /// SwiftUI sets this to `false` before it says what the user did, so it must not end the request.
    @State private var isPresented = false

    func body(content: Content) -> some View {
        #if os(iOS) || os(macOS) || os(visionOS)
        let request = coordinator.activeRequest
        content.fileImporter(
            isPresented: $isPresented,
            allowedContentTypes: request?.allowedContentTypes ?? [.item],
            allowsMultipleSelection: request?.allowsMultipleSelection ?? false
        ) { result in
            guard let request else { return }
            switch result {
            case .success(let urls):
                coordinator.completeRequest(id: request.id, urls: urls)
            case .failure(let error):
                FyreLoggers.engine.warning("File picker failed: \(error.localizedDescription, privacy: .private)")
                coordinator.cancelRequest(id: request.id)
            }
        } onCancellation: {
            guard let request else { return }
            coordinator.cancelRequest(id: request.id)
        }
        .onChange(of: request?.id, initial: true) { _, requestID in
            isPresented = requestID != nil
        }
        #else
        content
        #endif
    }
}

// MARK: - Share Capability

/// Built-in system share sheet provider (`NSSharingServicePicker` on macOS, `UIActivityViewController`
/// on iOS/visionOS, graceful `false` fallback on tvOS/watchOS or headless scenes).
public final class FyreShareProvider: FyreShareCapability, Sendable {
    public let capabilityID: String
    private let shareHandler: @Sendable (String?, String?, URL?) async -> Bool

    public init(capabilityID: String = FyreCapabilityID.share) {
        self.capabilityID = capabilityID
        self.shareHandler = { title, text, url in
            await Self.presentSystemShare(title: title, text: text, url: url)
        }
    }

    public init(
        capabilityID: String = FyreCapabilityID.share,
        share: @escaping @Sendable (String?, String?, URL?) async -> Bool
    ) {
        self.capabilityID = capabilityID
        self.shareHandler = share
    }

    public func share(title: String?, text: String?, url: URL?) async -> Bool {
        if let url {
            guard FyreNode.sanitizedURL(from: url.absoluteString, context: .share) != nil else {
                FyreLoggers.engine.warning(
                    "Rejected disallowed URL scheme in FyreShareProvider: '\(url.scheme ?? "<none>", privacy: .public)'"
                )
                return false
            }
        }
        return await shareHandler(title, text, url)
    }

    /// Assembles normalized non-empty share items from `title`, `text`, and `url`.
    /// Rejects any non-`http`/`https` URL (such as `file://` or `javascript:`).
    public static func buildShareItems(title: String?, text: String?, url: URL?) -> [Any] {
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
    private static func presentSystemShare(title: String?, text: String?, url: URL?) async -> Bool {
        let items = buildShareItems(title: title, text: text, url: url)
        guard !items.isEmpty else { return false }

        #if os(macOS)
        guard let window = NSApplication.shared.keyWindow ?? NSApplication.shared.mainWindow,
              window.isVisible,
              let contentView = window.contentView
        else {
            return false
        }
        let picker = NSSharingServicePicker(items: items)
        let anchorRect = NSRect(
            x: contentView.bounds.midX,
            y: contentView.bounds.midY,
            width: 1,
            height: 1
        )
        picker.show(relativeTo: anchorRect, of: contentView, preferredEdge: .minY)
        return true
        #elseif os(iOS) || os(visionOS)
        guard !Task.isCancelled,
              let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }),
              let rootVC = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController
                ?? scene.windows.first?.rootViewController
        else {
            return false
        }
        var presenter = rootVC
        while let next = presenter.presentedViewController {
            presenter = next
        }
        guard presenter.viewIfLoaded?.window != nil,
              !presenter.isBeingDismissed,
              !presenter.isBeingPresented,
              presenter.presentedViewController == nil
        else {
            return false
        }

        final class ShareCompletionGate: @unchecked Sendable {
            private var continuation: CheckedContinuation<Bool, Never>?
            private var finished = false

            @MainActor
            func install(_ continuation: CheckedContinuation<Bool, Never>) -> Bool {
                if finished {
                    continuation.resume(returning: false)
                    return false
                }
                self.continuation = continuation
                return true
            }

            @MainActor
            func finish(_ result: Bool) {
                guard !finished else { return }
                finished = true
                let cont = continuation
                continuation = nil
                cont?.resume(returning: result)
            }
        }

        let gate = ShareCompletionGate()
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

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard gate.install(continuation) else { return }
                activityVC.completionWithItemsHandler = { _, completed, _, _ in
                    Task { @MainActor in
                        gate.finish(completed)
                    }
                }
                presenter.present(activityVC, animated: true) {
                    // Guard against UIKit silently refusing presentation (which never calls completionWithItemsHandler).
                    if activityVC.presentingViewController == nil {
                        gate.finish(false)
                    }
                }
                if presenter.presentedViewController !== activityVC && !activityVC.isBeingPresented {
                    gate.finish(false)
                }
            }
        } onCancel: {
            Task { @MainActor in
                if activityVC.presentingViewController != nil {
                    activityVC.dismiss(animated: false)
                }
                gate.finish(false)
            }
        }
        #else
        return false
        #endif
    }
}

// MARK: - Registry Convenience

public extension FyreElementRegistry {
    /// Registers the standard privacy-safe Apple OS capability providers (Clipboard, Haptics,
    /// Share, and `.fileImporter`-backed File Picker) without linking CoreLocation, CoreMotion,
    /// or UserNotifications.
    func registerStandardCapabilities(filePickerCoordinator: FyreFilePickerCoordinator) {
        registerCapability(FyreClipboardProvider())
        registerCapability(FyreHapticsProvider())
        registerCapability(FyreShareProvider())
        registerCapability(FyreFilePickerProvider(coordinator: filePickerCoordinator))
    }
}
