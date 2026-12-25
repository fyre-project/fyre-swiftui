import Foundation
import os
import SwiftUI
import FyreBridge

/// Unified, non-trapping SwiftUI environment context for Fyre views and modifiers.
///
/// Unlike `@Environment(FyreTabSession.self)` (which traps with a fatal error if a view
/// is ever rendered outside a `FyreView` presentation hierarchy), `@Environment(\.fyreContext)`
/// always resolves to a valid value and safely degrades to `.detached` when absent.
public struct FyreRenderContext: @unchecked Sendable {
    private static let logger = Logger(subsystem: "FyreSwiftUI", category: "Resiliency")

    /// The active tab session, if attached.
    public let session: FyreTabSession?

    /// The active engine, if attached.
    public let engine: FyreEngine?

    /// The active modifier parser, if attached.
    public let modifierParser: ModifierParser?

    /// The nearest enclosing `FyreNode`, if attached.
    public let node: FyreNode?

    /// The active matched-geometry namespace, if attached.
    public let namespace: Namespace.ID?

    /// Whether nobody can use the page now, because another one covers it (events disabled).
    public let isFrozenSnapshot: Bool

    /// Safe fallback context when a view or modifier is rendered outside a live `FyreView`.
    public static let detached = FyreRenderContext()

    private init() {
        self.session = nil
        self.engine = nil
        self.modifierParser = nil
        self.node = nil
        self.namespace = nil
        self.isFrozenSnapshot = false
    }

    @MainActor
    public init(
        session: FyreTabSession?,
        engine: FyreEngine? = nil,
        modifierParser: ModifierParser? = nil,
        node: FyreNode? = nil,
        namespace: Namespace.ID? = nil,
        isFrozenSnapshot: Bool = false
    ) {
        self.session = session
        self.engine = engine ?? session?.engine
        self.modifierParser = modifierParser ?? (engine ?? session?.engine)?.modifierParser
        self.node = node
        self.namespace = namespace
        self.isFrozenSnapshot = isFrozenSnapshot
    }

    /// Returns a copy of this context bound to `node`.
    @MainActor
    public func withNode(_ node: FyreNode) -> FyreRenderContext {
        FyreRenderContext(
            session: session,
            engine: engine,
            modifierParser: modifierParser,
            node: node,
            namespace: namespace,
            isFrozenSnapshot: isFrozenSnapshot
        )
    }

    /// Returns a copy of this context bound to `namespace`.
    @MainActor
    public func withNamespace(_ namespace: Namespace.ID?) -> FyreRenderContext {
        FyreRenderContext(
            session: session,
            engine: engine,
            modifierParser: modifierParser,
            node: node,
            namespace: namespace,
            isFrozenSnapshot: isFrozenSnapshot
        )
    }

    /// Returns a copy of this context with ``isFrozenSnapshot`` updated.
    @MainActor
    public func withFrozenSnapshot(_ isFrozenSnapshot: Bool) -> FyreRenderContext {
        FyreRenderContext(
            session: session,
            engine: engine,
            modifierParser: modifierParser,
            node: node,
            namespace: namespace,
            isFrozenSnapshot: isFrozenSnapshot
        )
    }

    /// Whether this context is connected to a live `FyreTabSession`.
    public var isAttached: Bool {
        session != nil
    }

    /// The address in an attribute of `node`, such as `src`, for a view that opens it or loads something from there.
    ///
    /// It is complete, also if the page has written only a part of it. If a page may not use an address for this, for example because
    /// it leads into the network of the user, this is `nil`, and the author of the page gets a warning.
    @MainActor
    public func url(for name: String, of node: FyreNode, as use: FyreNode.FyreURLContext) -> URL? {
        node.safeURL(for: name, relativeTo: FyreControlHelpers.pageURL(of: node, in: session), context: use, session: session)
    }

    // MARK: - Safe Non-Trapping Dispatch Helpers

    @MainActor
    public func activate(_ nodeID: FyreNodeID) {
        guard !isFrozenSnapshot else { return }
        guard let session else {
            FyreDiagnostics.emit(
                code: .env001,
                message: "Ignored activate(\(nodeID)) in detached FyreRenderContext (no active FyreTabSession).",
                hint: "Host this view inside FyreView or attach .fyreSessionEnvironment(session).",
                node: node,
                dedupeKey: "detached-activate:\(nodeID)"
            )
            return
        }
        session.activate(nodeID)
    }

    @MainActor
    public func editControl(_ nodeID: FyreNodeID, state: FyreControlState, isFinal: Bool = false) {
        guard !isFrozenSnapshot else { return }
        guard let session else {
            FyreDiagnostics.emit(
                code: .env001,
                message: "Ignored editControl(\(nodeID)) in detached FyreRenderContext (no active FyreTabSession).",
                hint: "Host this view inside FyreView or attach .fyreSessionEnvironment(session).",
                node: node,
                dedupeKey: "detached-edit:\(nodeID)"
            )
            return
        }
        session.editControl(nodeID, state: state, isFinal: isFinal)
    }

    @MainActor
    public func setFocus(_ nodeID: FyreNodeID?) {
        guard !isFrozenSnapshot else { return }
        session?.setFocus(nodeID)
    }

    @MainActor
    public func setHover(_ nodeID: FyreNodeID, isHovering: Bool) {
        guard !isFrozenSnapshot else { return }
        session?.setHover(nodeID, isHovering: isHovering)
    }

    @MainActor
    public func dispatchCustomEvent(
        _ nodeID: FyreNodeID,
        name: String,
        detailJSON: String? = nil,
        isFromUser: Bool = false
    ) {
        guard !isFrozenSnapshot else { return }
        guard let session else {
            FyreDiagnostics.emit(
                code: .env001,
                message: "Ignored dispatchCustomEvent(\(nodeID), name: \"\(name)\") in detached FyreRenderContext (no active FyreTabSession).",
                hint: "Host this view inside FyreView or attach .fyreSessionEnvironment(session).",
                node: node,
                dedupeKey: "detached-custom-event:\(nodeID):\(name)"
            )
            return
        }
        session.dispatchCustomEvent(nodeID, name: name, detailJSON: detailJSON, isFromUser: isFromUser)
    }

    @MainActor
    public func dispatchCustomEvent(
        _ nodeID: FyreNodeID,
        name: String,
        detail: [String: Any],
        isFromUser: Bool = false
    ) {
        guard !isFrozenSnapshot else { return }
        guard let session else {
            FyreDiagnostics.emit(
                code: .env001,
                message: "Ignored dispatchCustomEvent(\(nodeID), name: \"\(name)\") in detached FyreRenderContext (no active FyreTabSession).",
                hint: "Host this view inside FyreView or attach .fyreSessionEnvironment(session).",
                node: node,
                dedupeKey: "detached-custom-event:\(nodeID):\(name)"
            )
            return
        }
        session.dispatchCustomEvent(nodeID, name: name, detail: detail, isFromUser: isFromUser)
    }

    @MainActor
    public func navigate(to url: URL) {
        guard !isFrozenSnapshot else { return }
        guard let session else {
            FyreDiagnostics.emit(
                code: .env001,
                message: "Ignored navigate(to: \"\(url.absoluteString)\") in detached FyreRenderContext (no active FyreTabSession).",
                hint: "Host this view inside FyreView or attach .fyreSessionEnvironment(session).",
                address: url,
                node: node,
                dedupeKey: "detached-navigate:\(url.absoluteString)"
            )
            return
        }
        session.navigate(to: url)
    }

    @MainActor
    public func recordDiagnostic(_ message: String, category: String = "resiliency") {
        if let session {
            session.recordDiagnostic(message, category: category)
        } else {
            Self.logger.warning("[\(category, privacy: .public)] \(message, privacy: .private)")
        }
    }
}

extension EnvironmentValues {
    /// Unified, non-trapping Fyre rendering context (defaults to ``FyreRenderContext/detached``).
    @Entry public var fyreContext: FyreRenderContext = .detached

    /// Active visionOS spatial presentation mode (`.window`, `.volume`, `.immersive`)
    /// advertised in the live `Accept: text/swiftui+vml; spatial=...` header.
    @Entry public var fyreSpatialMode: FyreSpatialMode? = nil
}
