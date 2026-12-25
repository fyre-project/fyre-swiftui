import Foundation
import Observation
import os
import SwiftUI
import FyreBridge
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// MARK: - Deep Links & Universal Links

/// Validation and URL-rewriting policy for incoming Universal Links and custom URL schemes.
///
/// Only an address of the app's own sites opens: the site of its first address, and ``FyreEngine/additionalSites``.
public struct FyreDeepLinkConfiguration: Sendable, Equatable {
    private static let forbiddenSchemes: Set<String> = [
        "javascript", "vbscript", "data", "file", "intent", "content", "blob", "about",
    ]

    /// Maps custom URL schemes (lowercased, e.g. `"fyreapp"`) to trusted web origins
    /// (e.g. `https://shop.example.com`), safely rewriting `fyreapp://products/42?tab=specs`
    /// into `https://shop.example.com/products/42?tab=specs` while blocking path traversal.
    public let customSchemeToOrigin: [String: URL]

    /// Optional final transformation applied after scheme/host validation or custom-scheme rewriting.
    /// Return `nil` to reject the URL.
    public let transform: (@Sendable (URL) -> URL?)?

    private let transformToken: UUID?

    public init(
        customSchemeToOrigin: [String: URL] = [:],
        transform: (@Sendable (URL) -> URL?)? = nil
    ) {
        var normalizedOrigins: [String: URL] = [:]
        normalizedOrigins.reserveCapacity(customSchemeToOrigin.count)
        for (scheme, origin) in customSchemeToOrigin {
            let key = scheme.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !key.isEmpty, !Self.forbiddenSchemes.contains(key) else { continue }
            normalizedOrigins[key] = origin
        }
        self.customSchemeToOrigin = normalizedOrigins
        self.transform = transform
        self.transformToken = transform == nil ? nil : UUID()
    }

    public static func == (lhs: FyreDeepLinkConfiguration, rhs: FyreDeepLinkConfiguration) -> Bool {
        lhs.customSchemeToOrigin == rhs.customSchemeToOrigin
            && lhs.transformToken == rhs.transformToken
    }

    /// Validates and optionally rewrites `incomingURL`, returning `nil` if it leads to none of the own sites of
    /// `engine`, or is rejected by the path-traversal checks of a custom scheme or by ``transform``.
    @MainActor
    public func resolve(_ incomingURL: URL, engine: FyreEngine) -> URL? {
        guard !FyreNode.containsURLInjectionBytes(incomingURL.absoluteString),
              let components = URLComponents(url: incomingURL, resolvingAgainstBaseURL: true),
              let scheme = components.scheme?.lowercased()
        else {
            return nil
        }
        func ownURL(_ url: URL) -> URL? {
            let address = url.absoluteString
            return engine.isOwnSite(address) ? FyreNode.sanitizedURL(from: address, context: .navigation) : nil
        }

        let url = if let origin = customSchemeToOrigin[scheme] {
            rewriteCustomScheme(components, to: origin)
        } else {
            incomingURL
        }
        guard let resolved = url.flatMap(ownURL) else { return nil }
        guard let transform else { return resolved }
        return transform(resolved).flatMap(ownURL)
    }

    /// Resolves `incomingURL`, or reports `FYRE-NAV-003` with its scheme and host.
    @MainActor
    func resolveOrReport(_ incomingURL: URL, session: FyreTabSession) -> URL? {
        if let resolved = resolve(incomingURL, engine: session.engine) {
            return resolved
        }
        FyreDiagnostics.emit(
            code: .nav003,
            severity: .warning,
            message: "Refused an address with scheme '\(incomingURL.scheme ?? "<none>")' and host '\(incomingURL.host() ?? "<none>")'",
            hint: "Only the app's own sites open. FyreEngine.additionalSites adds more of them.",
            address: incomingURL,
            session: session
        )
        return nil
    }

    private func rewriteCustomScheme(_ incoming: URLComponents, to origin: URL) -> URL? {
        // Reject userinfo or port injection on custom scheme URLs (e.g. myapp://user:pass@host/path).
        guard incoming.user == nil, incoming.password == nil, incoming.port == nil else {
            return nil
        }

        guard var originComponents = URLComponents(url: origin, resolvingAgainstBaseURL: true) else { return nil }

        var rawSegments: [String] = []

        if let rawHost = incoming.percentEncodedHost, !rawHost.isEmpty {
            guard let validatedHostSegment = Self.validatedPathSegment(rawHost) else {
                return nil
            }
            rawSegments.append(validatedHostSegment)
        }

        let rawPath = incoming.percentEncodedPath
        if Self.containsForbiddenRawSequence(rawPath) {
            return nil
        }
        if !rawPath.isEmpty {
            for rawPiece in rawPath.split(separator: "/", omittingEmptySubsequences: true) {
                guard let validated = Self.validatedPathSegment(String(rawPiece)) else {
                    return nil
                }
                rawSegments.append(validated)
            }
        }

        let originBasePath = originComponents.percentEncodedPath
        let trimmedBasePath: String
        if originBasePath == "/" || originBasePath.isEmpty {
            trimmedBasePath = ""
        } else if originBasePath.hasSuffix("/") {
            trimmedBasePath = String(originBasePath.dropLast())
        } else {
            trimmedBasePath = originBasePath
        }

        if rawSegments.isEmpty {
            originComponents.percentEncodedPath = trimmedBasePath.isEmpty ? "/" : trimmedBasePath
        } else {
            originComponents.percentEncodedPath = trimmedBasePath + "/" + rawSegments.joined(separator: "/")
        }

        if let query = incoming.percentEncodedQuery {
            guard !Self.containsNullOrControlBytes(query) else { return nil }
            originComponents.percentEncodedQuery = query
        }
        if let fragment = incoming.percentEncodedFragment {
            guard !Self.containsNullOrControlBytes(fragment) else { return nil }
            originComponents.percentEncodedFragment = fragment
        }

        guard let rewritten = originComponents.url else {
            return nil
        }

        // Verify standardized path cannot escape the origin's base path.
        if !trimmedBasePath.isEmpty {
            let expectedPrefix = (trimmedBasePath.removingPercentEncoding ?? trimmedBasePath)
            let standardizedPath = rewritten.standardized.path
            guard standardizedPath == expectedPrefix || standardizedPath.hasPrefix(expectedPrefix + "/") else {
                return nil
            }
        }

        return rewritten
    }

    private static func containsForbiddenRawSequence(_ value: String) -> Bool {
        let lower = value.lowercased()
        if lower.contains("\\") || lower.contains("%5c") || lower.contains("%00") || lower.contains("\0") {
            return true
        }
        return containsNullOrControlBytes(value)
    }

    private static func containsNullOrControlBytes(_ value: String) -> Bool {
        for scalar in value.unicodeScalars {
            if scalar.value < 0x20 || scalar.value == 0x7F {
                return true
            }
        }
        if let decoded = value.removingPercentEncoding {
            for scalar in decoded.unicodeScalars {
                if scalar.value < 0x20 || scalar.value == 0x7F {
                    return true
                }
            }
        }
        return false
    }

    private static func validatedPathSegment(_ rawSegment: String) -> String? {
        guard !rawSegment.isEmpty, !containsForbiddenRawSequence(rawSegment) else {
            return nil
        }
        guard let decoded = rawSegment.removingPercentEncoding else {
            return nil
        }
        if decoded == "." || decoded == ".." {
            return nil
        }
        if decoded.contains("/") || decoded.contains("\\") || decoded.contains("\0") {
            return nil
        }
        // Reject double-encoded traversal markers such as `%252e%252e`.
        if let doublyDecoded = decoded.removingPercentEncoding,
           doublyDecoded == "." || doublyDecoded == ".." || doublyDecoded.contains("/") || doublyDecoded.contains("\\")
        {
            return nil
        }
        return rawSegment
    }
}

/// Resolves incoming deep links / Universal Links against a ``FyreDeepLinkConfiguration``
/// and navigates a ``FyreTabSession``. A rejected link is reported as `FYRE-NAV-003`.
public struct FyreDeepLinkRouter: Sendable, Equatable {
    public let configuration: FyreDeepLinkConfiguration

    public init(configuration: FyreDeepLinkConfiguration = FyreDeepLinkConfiguration()) {
        self.configuration = configuration
    }

    /// Resolves `incomingURL` and navigates `session` if accepted, or reports `FYRE-NAV-003` if rejected.
    @MainActor
    @discardableResult
    public func handle(_ incomingURL: URL, session: FyreTabSession) -> URL? {
        guard let resolved = configuration.resolveOrReport(incomingURL, session: session) else {
            return nil
        }
        FyreLoggers.navigation.debug(
            "Navigating session \(session.id) to resolved deep link \(resolved.schemeAndHost, privacy: .public)"
        )
        session.navigate(to: resolved)
        return resolved
    }
}

// MARK: - Multi-Window `window.open` Scene Support

/// An address that a page opens in another window, with `window.open` or with the `target` of a form. SwiftUI shows it with
/// `WindowGroup(id:for: FyreWindowOpenRequest.self)`.
///
/// Two of these are equal if they are for the same window. So SwiftUI brings a window that is still there to the front, and opens no
/// second one.
public struct FyreWindowOpenRequest: Identifiable, Hashable, Codable, Sendable {
    /// Which window it is. The pages of a website find it again by the name that one of them has given to it.
    public let id: String
    public let url: URL
    public let targetName: String?
    public let features: String?
    /// The window group of the app in which it opens. `nil` if the app has opened the window itself.
    var windowID: String?

    public init(
        id: String = UUID().uuidString,
        url: URL,
        targetName: String? = nil,
        features: String? = nil
    ) {
        self.id = id
        self.url = url
        self.targetName = targetName
        self.features = features
    }

    /// `page` opens `url` in the window with this name, or in a new one if there is no name.
    init(url: URL, targetName: String?, openedBy page: URL?) {
        let site = page.flatMap { FyreNode.site(of: $0.absoluteString) } ?? "null"
        self.init(id: targetName.map { "\(site) \($0)" } ?? UUID().uuidString, url: url, targetName: targetName)
    }

    public static func == (first: FyreWindowOpenRequest, second: FyreWindowOpenRequest) -> Bool { first.id == second.id }

    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// What a `FyreView` shows first. The number grows whenever a page opens an address in its window, because it can be the same again.
struct FyreWindowAddress: Hashable {
    var url: URL?
    var number = 0
}

/// Coordinates `window.open` requests emitted through ``NavigationCoordinator/onWindowOpen``
/// with the windows of SwiftUI, or with what an app with a single window shows instead.
@Observable
@MainActor
public final class FyreWindowCoordinator {
    @ObservationIgnored private let _$observationRegistrar = FyreObservationRegistrar()

    private static let maxRetainedRequests = 64

    /// Most recently dispatched window-open request, if any.
    public private(set) var latestRequest: FyreWindowOpenRequest?

    /// Queue of unconsumed window-open requests awaiting scene dispatch (bounded at 64).
    public private(set) var pendingRequests: [FyreWindowOpenRequest] = []

    /// Bounded recent history of all accepted window-open requests (capped at 64).
    public private(set) var requestHistory: [FyreWindowOpenRequest] = []

    /// Monotonically incremented on every accepted request so SwiftUI modifiers can react
    /// cleanly without overwriting ``onOpenRequest``.
    public private(set) var dispatchRevision: UInt64 = 0

    /// Optional callback invoked on `@MainActor` whenever a valid request is dispatched.
    @ObservationIgnored
    public var onOpenRequest: (@MainActor (FyreWindowOpenRequest) -> Void)?

    @ObservationIgnored
    private var boundNavigations: [ObjectIdentifier: WeakNavigationBox] = [:]

    private struct WeakNavigationBox {
        weak var value: NavigationCoordinator?
    }

    public init() {}

    /// Binds this coordinator to `session.navigation.onWindowOpen`.
    public func bind(to session: FyreTabSession) {
        bind(to: session.navigation)
    }

    /// Binds this coordinator to `navigation.onWindowOpen`.
    public func bind(to navigation: NavigationCoordinator) {
        pruneDeadNavigations()
        let key = ObjectIdentifier(navigation)
        boundNavigations[key] = WeakNavigationBox(value: navigation)
        navigation.onWindowOpen = { [weak self] request in
            self?.dispatch(request)
        }
    }

    /// Unbinds this coordinator from `session.navigation`.
    public func unbind(from session: FyreTabSession) {
        unbind(from: session.navigation)
    }

    /// Unbinds this coordinator from `navigation`.
    public func unbind(from navigation: NavigationCoordinator) {
        let key = ObjectIdentifier(navigation)
        if boundNavigations.removeValue(forKey: key) != nil {
            navigation.onWindowOpen = nil
        }
        pruneDeadNavigations()
    }

    /// Records and dispatches `request`.
    ///
    /// An address that cannot be the one of a page is rejected and logged.
    public func dispatch(_ request: FyreWindowOpenRequest) {
        guard FyreNode.sanitizedURL(from: request.url.absoluteString, context: .navigation) != nil else {
            FyreLoggers.navigation.warning(
                "Rejected window.open request with unsafe or missing URL scheme '\(request.url.scheme ?? "<none>", privacy: .public)'"
            )
            return
        }
        latestRequest = request

        pendingRequests.append(request)
        if pendingRequests.count > Self.maxRetainedRequests {
            pendingRequests.removeFirst(pendingRequests.count - Self.maxRetainedRequests)
        }

        requestHistory.append(request)
        if requestHistory.count > Self.maxRetainedRequests {
            requestHistory.removeFirst(requestHistory.count - Self.maxRetainedRequests)
        }

        dispatchRevision &+= 1
        FyreLoggers.navigation.debug(
            "Dispatched window.open request for \(request.url.schemeAndHost, privacy: .public)"
        )
        onOpenRequest?(request)
    }

    /// Removes and returns all pending requests in FIFO order.
    @discardableResult
    public func consumeAllPendingRequests() -> [FyreWindowOpenRequest] {
        guard !pendingRequests.isEmpty else { return [] }
        let drained = pendingRequests
        pendingRequests.removeAll()
        return drained
    }

    private func pruneDeadNavigations() {
        let deadKeys = boundNavigations.compactMap { key, box in
            box.value == nil ? key : nil
        }
        for key in deadKeys {
            boundNavigations.removeValue(forKey: key)
        }
    }
}

/// Stands in for the windows of SwiftUI in the tests, because it opens none without an app.
struct FyreWindowsOfTest {
    let open: @MainActor (_ windowID: String?, FyreWindowOpenRequest) -> Void
}

extension EnvironmentValues {
    /// Optional ``FyreWindowCoordinator`` injected into the SwiftUI environment.
    @Entry public var fyreWindowCoordinator: FyreWindowCoordinator? = nil

    @Entry var windowsOfTest: FyreWindowsOfTest?
}

@MainActor
private struct FyreWindowOpenSupportModifier: ViewModifier {
    let session: FyreTabSession
    /// The window group in which the windows open. Without it, SwiftUI finds the one for the type of the request.
    let windowID: String?
    let externalCoordinator: FyreWindowCoordinator?
    let fallback: (@MainActor (FyreWindowOpenRequest) -> Void)?

    @State private var ownedCoordinator = FyreWindowCoordinator()
    @Environment(\.fyreWindowCoordinator) private var environmentCoordinator
    @Environment(\.windowsOfTest) private var windowsOfTest
    #if os(macOS) || os(iOS) || os(visionOS)
    @Environment(\.openWindow) private var openWindow
    @Environment(\.supportsMultipleWindows) private var supportsMultipleWindows
    #endif

    private var activeCoordinator: FyreWindowCoordinator {
        externalCoordinator ?? environmentCoordinator ?? ownedCoordinator
    }

    func body(content: Content) -> some View {
        let coordinator = activeCoordinator
        content
            .onAppear {
                coordinator.bind(to: session)
                drainPendingRequests(from: coordinator)
            }
            .onEveryChange(of: session.id) { _, _ in
                coordinator.bind(to: session)
            }
            .onDisappear {
                coordinator.unbind(from: session)
            }
            .onEveryChange(of: coordinator.dispatchRevision) { _, _ in
                drainPendingRequests(from: coordinator)
            }
    }

    private func drainPendingRequests(from coordinator: FyreWindowCoordinator) {
        for var request in coordinator.consumeAllPendingRequests() {
            if let showWindow {
                // SwiftUI does not tell a window that is there already about the new address.
                session.engine.show(request)
                // A page in the new window can open further ones in the same group.
                request.windowID = windowID
                showWindow(request)
            } else if let fallback {
                fallback(request)
            } else {
                FyreLoggers.navigation.info(
                    "The app has a single window, so its tab shows \(request.url.schemeAndHost, privacy: .public)"
                )
                session.navigate(to: request.url)
            }
        }
    }

    /// `nil` if the app has a single window, as on an iPhone. SwiftUI would open nothing there.
    private var showWindow: (@MainActor (FyreWindowOpenRequest) -> Void)? {
        if let windowsOfTest { return { windowsOfTest.open(windowID, $0) } }
        #if os(macOS) || os(iOS) || os(visionOS)
        if supportsMultipleWindows {
            return { request in
                if let windowID { openWindow(id: windowID, value: request) } else { openWindow(value: request) }
            }
        }
        #endif
        return nil
    }
}

extension View {
    /// Connects `session.navigation.onWindowOpen` to SwiftUI's `@Environment(\.openWindow)`
    /// (`WindowGroup(id: windowID, for: FyreWindowOpenRequest.self)`) on macOS, iPadOS, and visionOS.
    /// An app with a single window, such as on an iPhone, calls `fallback` instead, or its tab shows the page itself.
    ///
    /// Show such a window with `FyreView(window: request, engine: engine)`, so that a script can also close it.
    public func fyreWindowOpenSupport(
        session: FyreTabSession,
        windowID: String,
        fallback: (@MainActor (FyreWindowOpenRequest) -> Void)? = nil
    ) -> some View {
        fyreWindowOpenSupport(session: session, windowID: windowID, coordinator: nil, fallback: fallback)
    }

    /// Lets a page in a window that a page or the app has opened open further ones, too.
    @ViewBuilder
    func opensFurtherWindows(session: FyreTabSession, window: FyreWindowOpenRequest?) -> some View {
        if let window {
            modifier(FyreWindowOpenSupportModifier(
                session: session, windowID: window.windowID, externalCoordinator: nil, fallback: nil
            ))
        } else {
            self
        }
    }

    func fyreWindowOpenSupport(
        session: FyreTabSession,
        windowID: String,
        coordinator: FyreWindowCoordinator?,
        fallback: (@MainActor (FyreWindowOpenRequest) -> Void)? = nil
    ) -> some View {
        modifier(
            FyreWindowOpenSupportModifier(
                session: session,
                windowID: windowID,
                externalCoordinator: coordinator,
                fallback: fallback
            )
        )
    }
}

// MARK: - State Restoration (`@SceneStorage` + `NSUserActivity`)

/// Codable, finite scroll offset snapshot stored inside ``FyreRestorableSessionState``.
public struct FyreSavedScrollOffset: Codable, Sendable, Equatable, Hashable {
    public var x: Double
    public var y: Double
    /// The first row on screen, for a list, table or form. SwiftUI cannot scroll all of them to a position.
    public var row: String?

    public init(x: Double, y: Double, row: String? = nil) {
        self.x = x.isFinite ? max(0, x) : 0
        self.y = y.isFinite ? max(0, y) : 0
        self.row = row
    }

    #if canImport(CoreGraphics)
    public init(_ point: CGPoint) {
        self.init(x: Double(point.x), y: Double(point.y))
    }

    public var cgPoint: CGPoint {
        CGPoint(x: x, y: y)
    }
    #endif

    private enum CodingKeys: String, CodingKey {
        case x
        case y
        case row
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedX = try container.decode(Double.self, forKey: .x)
        let decodedY = try container.decode(Double.self, forKey: .y)
        guard decodedX.isFinite, decodedY.isFinite else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(
                    codingPath: decoder.codingPath,
                    debugDescription: "Scroll offset coordinates must be finite numbers."
                )
            )
        }
        self.x = max(0, decodedX)
        self.y = max(0, decodedY)
        self.row = try container.decodeIfPresent(String.self, forKey: .row)
    }
}

/// Errors reported by strict state-restoration encoding or decoding.
public enum FyreStateRestorationError: Error, Sendable, Equatable {
    case payloadTooLarge(byteCount: Int, limit: Int)
    case unsupportedSchemaVersion(Int)
    case unsafeURLScheme(String?)
    case corruptPayload
}

/// Bounded, `Codable` snapshot of a tab session's restorable URL, title, and scroll offsets.
///
/// Payloads larger than ``maxEncodedByteCount`` (64 KB), corrupt JSON blobs, unsupported
/// schema versions, and URLs without `https` are cleanly rejected during both encoding and decoding.
/// `http` counts for a server on this computer.
public struct FyreRestorableSessionState: Codable, Sendable, Equatable {
    /// Current serialized schema version.
    public static let currentSchemaVersion: Int = 1

    /// Maximum allowed encoded payload size in bytes (64 KB).
    public static let maxEncodedByteCount: Int = 65_536

    /// `NSUserActivity.userInfo` key storing encoded ``FyreRestorableSessionState`` data.
    public static let userActivityStateKey: String = "dev.fyre.swiftui.restorableSessionState"

    private static let maxCapturedScrollContainers = 64

    public let schemaVersion: Int
    public var currentURL: URL
    public var title: String?
    public var scrollOffsets: [String: FyreSavedScrollOffset]
    public var timestamp: Date

    public init(
        currentURL: URL,
        title: String? = nil,
        scrollOffsets: [String: FyreSavedScrollOffset] = [:],
        timestamp: Date = Date(),
        schemaVersion: Int = Self.currentSchemaVersion
    ) {
        self.schemaVersion = schemaVersion
        self.currentURL = currentURL
        self.title = title
        self.scrollOffsets = scrollOffsets
        self.timestamp = timestamp
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case currentURL
        case title
        case scrollOffsets
        case timestamp
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let version = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
        guard version == Self.currentSchemaVersion else {
            throw FyreStateRestorationError.unsupportedSchemaVersion(version)
        }
        let url = try container.decode(URL.self, forKey: .currentURL)
        guard Self.isSafeRestorableURL(url) else {
            throw FyreStateRestorationError.unsafeURLScheme(url.scheme)
        }
        let title = try container.decodeIfPresent(String.self, forKey: .title)
        let scrollOffsets = try container.decodeIfPresent([String: FyreSavedScrollOffset].self, forKey: .scrollOffsets) ?? [:]
        let timestamp = try container.decode(Date.self, forKey: .timestamp)
        guard timestamp.timeIntervalSinceReferenceDate.isFinite else {
            throw FyreStateRestorationError.corruptPayload
        }

        self.schemaVersion = version
        self.currentURL = url
        self.title = title
        self.scrollOffsets = scrollOffsets
        self.timestamp = timestamp
    }

    /// Encodes this state to JSON, returning `nil` if the URL is unsafe or the resulting
    /// payload exceeds ``maxEncodedByteCount`` (64 KB).
    public func encodedData() -> Data? {
        try? encodedDataStrict()
    }

    /// Encodes this state to JSON, throwing ``FyreStateRestorationError`` on validation or size failure.
    public func encodedDataStrict(maxByteCount: Int = Self.maxEncodedByteCount) throws -> Data {
        guard schemaVersion == Self.currentSchemaVersion else {
            throw FyreStateRestorationError.unsupportedSchemaVersion(schemaVersion)
        }
        guard Self.isSafeRestorableURL(currentURL) else {
            throw FyreStateRestorationError.unsafeURLScheme(currentURL.scheme)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(self)
        guard data.count <= maxByteCount else {
            throw FyreStateRestorationError.payloadTooLarge(byteCount: data.count, limit: maxByteCount)
        }
        return data
    }

    /// Decodes a ``FyreRestorableSessionState`` from `data`, cleanly returning `nil` for
    /// empty, oversized (>64 KB), corrupt, unsupported-version, or unsafe-URL payloads.
    public static func decode(from data: Data) -> FyreRestorableSessionState? {
        try? decodeStrict(from: data)
    }

    /// Decodes a ``FyreRestorableSessionState`` from `data`, throwing typed validation errors.
    public static func decodeStrict(
        from data: Data,
        maxByteCount: Int = Self.maxEncodedByteCount
    ) throws -> FyreRestorableSessionState {
        guard !data.isEmpty else {
            throw FyreStateRestorationError.corruptPayload
        }
        guard data.count <= maxByteCount else {
            throw FyreStateRestorationError.payloadTooLarge(byteCount: data.count, limit: maxByteCount)
        }
        do {
            let decoded = try JSONDecoder().decode(FyreRestorableSessionState.self, from: data)
            guard decoded.schemaVersion == Self.currentSchemaVersion else {
                throw FyreStateRestorationError.unsupportedSchemaVersion(decoded.schemaVersion)
            }
            guard Self.isSafeRestorableURL(decoded.currentURL) else {
                throw FyreStateRestorationError.unsafeURLScheme(decoded.currentURL.scheme)
            }
            return decoded
        } catch let error as FyreStateRestorationError {
            throw error
        } catch {
            throw FyreStateRestorationError.corruptPayload
        }
    }

    /// Captures the active URL, title, and current scroll container offsets from `session`.
    @MainActor
    public static func capture(from session: FyreTabSession) -> FyreRestorableSessionState? {
        guard let activeEntry = activeNavigationEntry(in: session.navigation),
              isSafeRestorableURL(activeEntry.url)
        else {
            return nil
        }

        var offsets: [String: FyreSavedScrollOffset] = [:]
        for (node, metrics, row) in scrolledContainers(in: session) {
            offsets[elementKey(for: node)] = FyreSavedScrollOffset(
                x: metrics.offsetX,
                y: metrics.offsetY,
                row: row.map(elementKey)
            )
        }

        return FyreRestorableSessionState(
            currentURL: activeEntry.url,
            title: activeEntry.title,
            scrollOffsets: offsets,
            timestamp: Date()
        )
    }

    /// What the user has scrolled on the page of the engine. A container with rows also says which one is the first.
    @MainActor
    static func scrolledContainers(
        in session: FyreTabSession
    ) -> [(node: FyreNode, metrics: FyreScrollMetrics, row: FyreNode?)] {
        var containers: [(FyreNode, FyreScrollMetrics, FyreNode?)] = []
        var stack = [session.store.root].compactMap(\.self)
        while let node = stack.popLast(), containers.count < Self.maxCapturedScrollContainers {
            if node.isScrollContainer,
               let metrics = session.geometry.scrollPosition(for: node.id),
               metrics.offsetX > 0 || metrics.offsetY > 0
            {
                // The user can leave while a list still moves.
                containers.append((node, metrics, node.hasRows ? node.firstRow ?? node.firstRowOnScreen : nil))
            }
            stack.append(contentsOf: node.children.reversed())
        }
        return containers
    }

    @MainActor
    static func activeNavigationEntry(in navigation: NavigationCoordinator) -> NavigationCoordinator.StackEntry? {
        navigation.activeFullScreenCover
            ?? navigation.activeSheet
            ?? navigation.path.last
            ?? navigation.rootEntry
    }

    @MainActor
    static func elementKey(for node: FyreNode) -> String {
        if let explicitID = node.explicitID, !explicitID.isEmpty {
            return "id:\(explicitID)"
        }
        return "node:\(node.id)"
    }

    static func isSafeRestorableURL(_ url: URL) -> Bool {
        FyreNode.site(of: url.absoluteString) != nil
    }
}

/// Deterministic coordinator for persisting and restoring ``FyreRestorableSessionState``
/// across scene relaunches (used internally by `.fyreStateRestoration(...)` and testable directly).
@MainActor
public final class FyreSessionStateRestorer {
    private var hasAttemptedRestore: Bool = false
    private var pendingScrollOffsets: [String: FyreSavedScrollOffset] = [:]

    public init() {}

    /// Captures and encodes `session`'s active state for persistence.
    public func captureEncodedData(from session: FyreTabSession) -> Data? {
        guard let state = FyreRestorableSessionState.capture(from: session) else {
            return nil
        }
        guard let data = state.encodedData() else {
            FyreLoggers.navigation.warning(
                "Skipped persisting session state exceeding \(FyreRestorableSessionState.maxEncodedByteCount) bytes"
            )
            return nil
        }
        return data
    }

    /// Restores a previously persisted session URL into `session` on initial relaunch when
    /// `explicitOverrideURL == nil` and the current URL is unset or still equals `defaultURL`.
    /// `deepLinkConfiguration` has to accept the URL.
    @discardableResult
    public func restoreIfNeeded(
        into session: FyreTabSession,
        from storedData: Data?,
        defaultURL: URL? = nil,
        explicitOverrideURL: URL? = nil,
        deepLinkConfiguration: FyreDeepLinkConfiguration = FyreDeepLinkConfiguration(),
        maxAge: TimeInterval? = nil,
        now: Date = Date()
    ) -> FyreRestorableSessionState? {
        guard !hasAttemptedRestore else { return nil }
        hasAttemptedRestore = true

        guard explicitOverrideURL == nil else {
            return nil
        }
        guard let storedData, var restored = decodeOrReport(storedData, session: session) else {
            return nil
        }
        if let maxAge, maxAge >= 0, now.timeIntervalSince(restored.timestamp) > maxAge {
            return nil
        }

        let currentURL = FyreRestorableSessionState.activeNavigationEntry(in: session.navigation)?.url
        let canRestoreURL = (currentURL == nil || currentURL == defaultURL)
        guard canRestoreURL,
              let restoredURL = deepLinkConfiguration.resolveOrReport(restored.currentURL, session: session)
        else {
            return nil
        }
        restored.currentURL = restoredURL

        pendingScrollOffsets = restored.scrollOffsets
        if restored.currentURL != currentURL {
            FyreLoggers.navigation.info(
                "Restoring session \(session.id) to persisted URL \(restored.currentURL.schemeAndHost, privacy: .public)"
            )
            session.navigate(to: restored.currentURL)
        } else {
            applyPendingScrollOffsetsIfPossible(to: session)
        }
        return restored
    }

    /// Applies any pending restored scroll offsets once the matching elements have arrived.
    public func applyPendingScrollOffsetsIfPossible(to session: FyreTabSession) {
        guard !pendingScrollOffsets.isEmpty, let root = session.store.root else { return }

        var matchedKeys: [String] = []
        var stack: [FyreNode] = [root]
        while let node = stack.popLast() {
            if node.isScrollContainer {
                let key = FyreRestorableSessionState.elementKey(for: node)
                if let saved = pendingScrollOffsets[key], restore(saved, of: node, in: session) {
                    matchedKeys.append(key)
                }
            }
            if !node.children.isEmpty {
                for child in node.children.reversed() {
                    stack.append(child)
                }
            }
        }

        for key in matchedKeys {
            pendingScrollOffsets.removeValue(forKey: key)
        }
    }

    /// Returns `false` if the row has not arrived yet.
    private func restore(_ saved: FyreSavedScrollOffset, of container: FyreNode, in session: FyreTabSession) -> Bool {
        guard let rowKey = saved.row else {
            session.scrollTo(containerNodeID: container.id, x: saved.x, y: saved.y, animated: false)
            return true
        }
        var stack = container.children
        while let node = stack.popLast() {
            if FyreRestorableSessionState.elementKey(for: node) == rowKey {
                session.scroll(container, toRow: node)
                return true
            }
            stack.append(contentsOf: node.children)
        }
        return false
    }

    /// Extracts a restorable URL from an incoming `NSUserActivity` (from Handoff or Spotlight)
    /// and navigates `session` if `deepLinkConfiguration` accepts it.
    @discardableResult
    public func continueUserActivity(
        _ activity: NSUserActivity,
        into session: FyreTabSession,
        deepLinkConfiguration: FyreDeepLinkConfiguration = FyreDeepLinkConfiguration()
    ) -> URL? {
        let stateData = activity.userInfo?[FyreRestorableSessionState.userActivityStateKey] as? Data
        let state = stateData.flatMap { decodeOrReport($0, session: session) }
        guard let incomingURL = state?.currentURL ?? activity.webpageURL,
              let url = deepLinkConfiguration.resolveOrReport(incomingURL, session: session)
        else {
            return nil
        }
        pendingScrollOffsets = state?.scrollOffsets ?? [:]
        session.navigate(to: url)
        return url
    }

    /// Decodes a saved session, or reports `FYRE-NAV-003` with the reason.
    private func decodeOrReport(_ data: Data, session: FyreTabSession) -> FyreRestorableSessionState? {
        do {
            return try FyreRestorableSessionState.decodeStrict(from: data)
        } catch {
            FyreDiagnostics.emit(
                code: .nav003,
                severity: .warning,
                message: "Dropped a saved session: \(error)",
                session: session
            )
            return nil
        }
    }

    #if !os(tvOS) && !os(watchOS)
    /// Describes the page of `session` in `activity`, for Handoff and system search.
    ///
    /// What follows the path of its address can hold a login token. It stays in the app, unless
    /// `isEligibleForSearch` is `true`.
    func advertise(_ session: FyreTabSession, in activity: NSUserActivity, isEligibleForSearch: Bool) {
        guard var state = FyreRestorableSessionState.capture(from: session),
              var address = URLComponents(url: state.currentURL, resolvingAgainstBaseURL: true)
        else {
            return
        }
        if !isEligibleForSearch {
            address.query = nil
            address.fragment = nil
        }
        guard let url = address.url else { return }
        state.currentURL = url

        activity.title = state.title ?? url.host
        activity.webpageURL = url
        activity.isEligibleForHandoff = true
        activity.isEligibleForSearch = isEligibleForSearch
        activity.targetContentIdentifier = url.absoluteString
        if let encoded = state.encodedData() {
            activity.addUserInfoEntries(from: [
                FyreRestorableSessionState.userActivityStateKey: encoded,
            ])
        }
    }
    #endif
}

@MainActor
private struct FyreStateRestorationModifier: ViewModifier {
    private struct NavigationFingerprint: Equatable {
        let entryKey: String?
        let url: URL?
        let title: String?
        let entryIndex: Int
    }

    let session: FyreTabSession
    let defaultURL: URL?
    let explicitOverrideURL: URL?
    let deepLinkConfiguration: FyreDeepLinkConfiguration
    let activityType: String?
    let isEligibleForSearch: Bool
    let maxAge: TimeInterval?

    @SceneStorage private var storedStateData: Data?
    @State private var restorer = FyreSessionStateRestorer()
    @Environment(\.scenePhase) private var scenePhase

    init(
        session: FyreTabSession,
        storageKey: String,
        defaultURL: URL?,
        explicitOverrideURL: URL?,
        deepLinkConfiguration: FyreDeepLinkConfiguration,
        activityType: String?,
        isEligibleForSearch: Bool,
        maxAge: TimeInterval?
    ) {
        self.session = session
        self.defaultURL = defaultURL
        self.explicitOverrideURL = explicitOverrideURL
        self.deepLinkConfiguration = deepLinkConfiguration
        self.activityType = activityType
        self.isEligibleForSearch = isEligibleForSearch
        self.maxAge = maxAge
        self._storedStateData = SceneStorage(storageKey)
    }

    private var navigationFingerprint: NavigationFingerprint {
        let activeEntry = FyreRestorableSessionState.activeNavigationEntry(in: session.navigation)
        return NavigationFingerprint(
            entryKey: session.navigation.activeEntryKey,
            url: activeEntry?.url,
            title: activeEntry?.title,
            entryIndex: session.navigation.currentEntryIndex
        )
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        let fingerprint = navigationFingerprint
        let baseContent = content
            .onAppear {
                _ = restorer.restoreIfNeeded(
                    into: session,
                    from: storedStateData,
                    defaultURL: defaultURL,
                    explicitOverrideURL: explicitOverrideURL,
                    deepLinkConfiguration: deepLinkConfiguration,
                    maxAge: maxAge
                )
            }
            .onEveryChange(of: fingerprint) { _, _ in
                persistCurrentState()
                restorer.applyPendingScrollOffsetsIfPossible(to: session)
            }
            .onEveryChange(of: session.store.lastSequence) { _, _ in
                restorer.applyPendingScrollOffsetsIfPossible(to: session)
            }
            .onEveryChange(of: scenePhase) { _, newPhase in
                if newPhase == .inactive || newPhase == .background {
                    persistCurrentState()
                }
            }

        #if !os(tvOS) && !os(watchOS)
        if let activityType, !activityType.isEmpty {
            baseContent
                .userActivity(activityType, isActive: fingerprint.url != nil) { activity in
                    restorer.advertise(session, in: activity, isEligibleForSearch: isEligibleForSearch)
                }
                .onContinueUserActivity(activityType) { activity in
                    _ = restorer.continueUserActivity(
                        activity,
                        into: session,
                        deepLinkConfiguration: deepLinkConfiguration
                    )
                }
        } else {
            baseContent
        }
        #else
        baseContent
        #endif
    }

    private func persistCurrentState() {
        storedStateData = restorer.captureEncodedData(from: session) ?? storedStateData
    }
}

extension View {
    /// Persists `session`'s active URL, title, and scroll offsets in `@SceneStorage` whenever
    /// navigation updates or the scene backgrounds, restoring on relaunch when no explicit
    /// override URL is supplied. With an `activityType`, also advertises and continues an
    /// `NSUserActivity` for Handoff and macOS/iPadOS/visionOS scene restoration.
    ///
    /// - Parameters:
    ///   - deepLinkConfiguration: The rules that a restored or continued URL has to pass, usually the
    ///     same as for deep links. Their `transform` runs again on a URL that it has already changed.
    ///   - isEligibleForSearch: Whether system search may find the page. The activity then also holds the
    ///     query and the fragment of its URL, which can contain a login token. Otherwise they stay in the app.
    public func fyreStateRestoration(
        session: FyreTabSession,
        storageKey: String = "fyre.restoredSessionState",
        defaultURL: URL? = nil,
        explicitOverrideURL: URL? = nil,
        deepLinkConfiguration: FyreDeepLinkConfiguration = FyreDeepLinkConfiguration(),
        activityType: String? = nil,
        isEligibleForSearch: Bool = false,
        maxAge: TimeInterval? = nil
    ) -> some View {
        modifier(
            FyreStateRestorationModifier(
                session: session,
                storageKey: storageKey,
                defaultURL: defaultURL,
                explicitOverrideURL: explicitOverrideURL,
                deepLinkConfiguration: deepLinkConfiguration,
                activityType: activityType,
                isEligibleForSearch: isEligibleForSearch,
                maxAge: maxAge
            )
        )
    }
}

// MARK: - Offline & Reconnect UX

/// What ``FyreOfflineBannerView`` and ``FyreView`` do when the network comes back.
@MainActor
public enum FyreReconnectPolicy {
    /// Tries the page again if it has failed or lost its connection. A page that works only loads again with
    /// `autoReloadOnReconnect`, because it can have what the user has entered.
    ///
    /// Nobody has asked for it, so it never sends a form a second time.
    @discardableResult
    public static func handleReconnect(
        session: FyreTabSession,
        autoReloadOnReconnect: Bool
    ) -> Bool {
        let hasFailed = switch session.connectionState {
        case .disconnected, .error: true
        case .launch, .connecting, .connected: session.lastNavigationError != nil || session.lastNavigationFailure != nil
        }
        guard hasFailed || autoReloadOnReconnect else { return false }
        session.retry(isFromUser: false)
        return true
    }
}

/// Non-blocking top banner rendered cleanly while ``FyreReachabilityMonitor/isConnected`` is
/// `false` and the session is not already serving a connected offline-first PWA body or custom
/// VML §3.3 `<template rel="disconnected">` overlay.
///
/// Always keeps a zero-sized observer mounted to start `reachability`, forward snapshots to
/// `session.engine.setNetworkReachability(_:)`, and auto-retry failed or disconnected sessions
/// on offline -> online transitions.
@MainActor
public struct FyreOfflineBannerView: View {
    public let session: FyreTabSession
    public let reachability: FyreReachabilityMonitor
    public let autoReloadOnReconnect: Bool
    public let showWhenConnected: Bool
    public let onRetry: (@MainActor () -> Void)?

    public init(
        session: FyreTabSession,
        reachability: FyreReachabilityMonitor,
        autoReloadOnReconnect: Bool = false,
        showWhenConnected: Bool = false,
        onRetry: (@MainActor () -> Void)? = nil
    ) {
        self.session = session
        self.reachability = reachability
        self.autoReloadOnReconnect = autoReloadOnReconnect
        self.showWhenConnected = showWhenConnected
        self.onRetry = onRetry
    }

    /// Does what the button "Retry" of the banner does: calls `onRetry`, or else ``FyreTabSession/retry(isFromUser:)``.
    public func triggerManualRetry() {
        if let onRetry {
            onRetry()
        } else {
            session.retry()
        }
    }

    private var shouldShowBanner: Bool {
        let _ = session.engine.lifecycleTemplates.revision
        guard !reachability.isConnected else { return false }
        let shouldSurfaceOffline = showWhenConnected
            || session.connectionState != .connected
            || !session.hasRenderedBody
        guard shouldSurfaceOffline else { return false }
        let hasCustomDisconnectedTemplate = session.engine.lifecycleTemplates.template(
            for: .disconnected,
            origin: session.activeOrigin
        ) != nil
        return !hasCustomDisconnectedTemplate
    }

    public var body: some View {
        let currentReachability = reachability.currentSnapshot

        // Keep a zero-sized concrete observer node mounted at all times so `onAppear`,
        // `onEveryChange(of: currentReachability)`, and `onEveryChange(of: reconnectRevision)` fire
        // reliably even while initially online and at the exact moment `isConnected` flips.
        SwiftUI.ZStack(alignment: .top) {
            SwiftUI.Color.clear
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .onAppear {
                    reachability.startIfNeeded()
                    session.engine.setNetworkReachability(reachability.currentSnapshot)
                }
                .onEveryChange(of: currentReachability) { _, newSnapshot in
                    session.engine.setNetworkReachability(newSnapshot)
                }
                .onEveryChange(of: reachability.reconnectRevision) { _, _ in
                    _ = FyreReconnectPolicy.handleReconnect(
                        session: session,
                        autoReloadOnReconnect: autoReloadOnReconnect
                    )
                }

            if shouldShowBanner {
                SwiftUI.HStack(spacing: 10) {
                    SwiftUI.Image(systemName: "wifi.slash")
                        .foregroundStyle(.orange)
                    SwiftUI.Text(.ofClient("Offline — waiting for connection"))
                        .font(.caption)
                        .lineLimit(2)
                        .foregroundStyle(.primary)
                    SwiftUI.Spacer(minLength: 8)
                    SwiftUI.Button(.ofClient("Retry")) {
                        triggerManualRetry()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityIdentifier("fyre.offline.retry")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    .regularMaterial,
                    in: SwiftUI.RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
                .shadow(radius: 4)
                .padding(.top, 10)
                .padding(.horizontal, 14)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("fyre.offline.banner")
            }
        }
    }
}

/// Startup-phase offline banner and reconnect observer used when `FyreView` has not yet
/// opened a ``FyreTabSession`` (for example, when initial tab creation failed while offline).
@MainActor
struct FyreStartupOfflineBannerView: View {
    let engine: FyreEngine
    let reachability: FyreReachabilityMonitor
    let hasStartupError: Bool
    let autoReloadOnReconnect: Bool
    let suppressBanner: Bool
    let onRetry: @MainActor () -> Void

    init(
        engine: FyreEngine,
        reachability: FyreReachabilityMonitor,
        hasStartupError: Bool,
        autoReloadOnReconnect: Bool,
        suppressBanner: Bool = false,
        onRetry: @escaping @MainActor () -> Void
    ) {
        self.engine = engine
        self.reachability = reachability
        self.hasStartupError = hasStartupError
        self.autoReloadOnReconnect = autoReloadOnReconnect
        self.suppressBanner = suppressBanner
        self.onRetry = onRetry
    }

    var body: some View {
        let currentReachability = reachability.currentSnapshot

        SwiftUI.ZStack(alignment: .top) {
            SwiftUI.Color.clear
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .onAppear {
                    reachability.startIfNeeded()
                    engine.setNetworkReachability(reachability.currentSnapshot)
                }
                .onEveryChange(of: currentReachability) { _, newSnapshot in
                    engine.setNetworkReachability(newSnapshot)
                }
                .onEveryChange(of: reachability.reconnectRevision) { _, _ in
                    if hasStartupError || autoReloadOnReconnect {
                        onRetry()
                    }
                }

            if !reachability.isConnected && !suppressBanner {
                SwiftUI.HStack(spacing: 10) {
                    SwiftUI.Image(systemName: "wifi.slash")
                        .foregroundStyle(.orange)
                    SwiftUI.Text(.ofClient("Offline — waiting for connection"))
                        .font(.caption)
                        .lineLimit(2)
                        .foregroundStyle(.primary)
                    SwiftUI.Spacer(minLength: 8)
                    SwiftUI.Button(.ofClient("Retry")) {
                        onRetry()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityIdentifier("fyre.offline.retry")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    .regularMaterial,
                    in: SwiftUI.RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
                .shadow(radius: 4)
                .padding(.top, 10)
                .padding(.horizontal, 14)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("fyre.offline.banner")
            }
        }
    }
}
