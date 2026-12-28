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

    /// The address that a modifier has from a style, such as `/terms`, for a view that opens it or loads something from there.
    ///
    /// Like an address in an attribute, it is complete, and relative to the page with ``node``, also while another page covers that one or is on
    /// its way. If a page may not use an address for this, or if there is none, this is `nil`, and the author of the page gets a warning, once for
    /// each element.
    ///
    /// Ask in the `body` of the modifier. SwiftUI then updates it when the page gets another address, and a modifier that is read from a style also
    /// serves other elements and pages.
    ///
    /// An offline, loading or error screen has no address of its own. There, it is relative to the page that the screen hides. If no page has been
    /// there yet, a relative address leads nowhere, and this is `nil`. A whole address, such as `https://example.com/`, needs no page.
    ///
    /// An address in a stylesheet is relative to that stylesheet. The engine has completed it already if the style writes `URL(string: "/terms")`, but
    /// not if it only writes the text.
    @MainActor
    public func url(_ address: String, as use: FyreNode.FyreURLContext) -> URL? {
        let page = node.flatMap { FyreControlHelpers.pageURL(of: $0, in: session) }
        if let url = FyreNode.sanitizedURL(from: address, relativeTo: page, context: use) { return url }
        FyreDiagnostics.emit(
            code: .mod002, message: "Refused the address \"\(address)\" in a style.", hint: use.rule, node: node, session: session,
            dedupeKey: "style-url:\(node?.instanceID.description ?? ""):\(address)", deferSessionRecord: true
        )
        return nil
    }

    // MARK: - What a Page May Do

    /// Whether this is an offline, loading or error screen of the app, and no page.
    ///
    /// Nothing works there but the buttons that lead back to a page. So a view that talks to the system by itself, such as one that sells something,
    /// has to turn that off: `.disabled(page.isLifecycleScreen)`.
    @MainActor
    public var isLifecycleScreen: Bool { session?.isLifecycleScreen == true }

    /// Whether the page may use a capability, such as `FyreCapabilityID.geolocation`: the app has it, and the page is on one of the app's own sites.
    ///
    /// Ask this before a view shows something that a page could only find out with the capability. A map, for example, tells a page where the user is, because
    /// the page knows what is in its middle. Ask in the `body`, and SwiftUI updates the view when the answer changes.
    @MainActor
    public func mayUse(_ capability: String) -> Bool {
        guard let session, !session.isLifecycleScreen else { return false }
        return session.engine.offers(capability, to: node.map(session.pageURL(of:)) ?? session.pageURL)
    }

    /// Tells the author of the page what an element cannot do, and why, in the console of the page and in ``FyreDiagnostics``.
    ///
    /// The author reads each message once for each element. So a view can call this in its `body`, every time. What is wrong with an attribute
    /// reports ``FyreNode/attributeValue(for:expected:session:parse:)``, and what is wrong with an argument does ``FyreArguments``.
    @MainActor
    public func report(_ message: String, hint: String? = nil) {
        FyreDiagnostics.emit(
            code: .view002, message: message, hint: hint, node: node, session: session,
            dedupeKey: "app:\(node?.instanceID.description ?? ""):\(message)", deferSessionRecord: true
        )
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
