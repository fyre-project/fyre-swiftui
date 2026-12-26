import Foundation
import os
import SwiftUI
import FyreBridge

/// The page around a view or a modifier of the app.
///
/// Read it with `@Environment(\.fyreContext)`, and tell the page with it what the user does. Outside of a ``FyreView`` there is no page.
/// Then its methods do nothing, and report that.
public struct FyreRenderContext: @unchecked Sendable {
    private static let logger = Logger(subsystem: "FyreSwiftUI", category: "Resiliency")

    /// The active tab session, if attached.
    public let session: FyreTabSession?

    /// The active engine, if attached.
    let engine: FyreEngine?

    /// The active modifier parser, if attached.
    let modifierParser: ModifierParser?

    /// The nearest enclosing `FyreNode`, if attached.
    public let node: FyreNode?

    /// The active matched-geometry namespace, if attached.
    let namespace: Namespace.ID?

    /// Whether nobody can use the page now, because another one covers it (events disabled).
    public let isFrozenSnapshot: Bool

    /// Safe fallback context when a view or modifier is rendered outside a live `FyreView`.
    static let detached = FyreRenderContext()

    private init() {
        self.session = nil
        self.engine = nil
        self.modifierParser = nil
        self.node = nil
        self.namespace = nil
        self.isFrozenSnapshot = false
    }

    @MainActor
    init(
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
    func withNode(_ node: FyreNode) -> FyreRenderContext {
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
    func withNamespace(_ namespace: Namespace.ID?) -> FyreRenderContext {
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
    func withFrozenSnapshot(_ isFrozenSnapshot: Bool) -> FyreRenderContext {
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
    var isAttached: Bool {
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
        guard !drops("click", of: nodeID) else { return }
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
        guard !drops("input", of: nodeID) else { return }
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
        guard !drops(nodeID == nil ? "blur" : "focus", of: nodeID) else { return }
        session?.setFocus(nodeID)
    }

    @MainActor
    func setHover(_ nodeID: FyreNodeID, isHovering: Bool) {
        guard !drops("hover", of: nodeID) else { return }
        session?.setHover(nodeID, isHovering: isHovering)
    }

    @MainActor
    public func dispatchCustomEvent(
        _ nodeID: FyreNodeID,
        name: String,
        detailJSON: String? = nil,
        isFromUser: Bool = false
    ) {
        guard !drops(name, of: nodeID) else { return }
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
        guard !drops(name, of: nodeID) else { return }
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
    public func navigate(to url: URL, presentationHint: FyrePresentationHint? = nil) {
        guard !drops("navigate", of: node?.id) else { return }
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
        session.navigate(to: url, presentationHint: presentationHint)
    }

    /// Whether the page of this context is frozen, so that `event` goes nowhere.
    @MainActor
    private func drops(_ event: String, of nodeID: FyreNodeID?) -> Bool {
        guard isFrozenSnapshot else { return false }
        // The store of the tab can have the nodes of the next page already.
        let target = node?.id == nodeID ? node : nodeID.flatMap { session?.store.node(for: $0) }
        _ = session?.drops(event, of: target, if: true)
        return true
    }

    @MainActor
    func recordDiagnostic(_ message: String, category: String = "resiliency") {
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
