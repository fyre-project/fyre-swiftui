import Foundation

/// Canonical capability identifiers registered in ``FyreElementRegistry`` and routed
/// through Crane's optional Host Capability VTable (`crane_host_capabilities_t`).
public enum FyreCapabilityID {
    public static let clipboard = "fyre.clipboard"
    public static let filePicker = "fyre.filePicker"
    public static let files = "fyre.files"
    public static let share = "fyre.share"
    public static let haptics = "fyre.haptics"
    public static let geolocation = "fyre.geolocation"
    public static let motion = "fyre.motion"
    public static let notifications = "fyre.notifications"
}

/// Base protocol for host-provided native capabilities exposed to the engine.
///
/// Any method can throw a ``FyreCallError``, for example if the user has refused. The page gets any other error as an
/// `OperationError`.
public protocol FyreCapabilityProvider: Sendable {
    var capabilityID: String { get }
    /// Whether this device and this app can do it at all. If not, registering it does nothing.
    var isAvailable: Bool { get }
}

public extension FyreCapabilityProvider {
    var isAvailable: Bool { true }
}

/// Clipboard read/write capability.
public protocol FyreClipboardCapability: FyreCapabilityProvider {
    func readString() async throws -> String?
    func writeString(_ value: String) async throws -> Bool
}

/// System share sheet capability.
public protocol FyreShareCapability: FyreCapabilityProvider {
    /// Returns `false` if the user has changed their mind.
    func share(title: String?, text: String?, url: URL?) async throws -> Bool
}

/// Geographic coordinates returned by ``FyreGeolocationCapability``.
public struct FyreGeolocationCoordinates: Sendable, Equatable {
    public let latitude: Double
    public let longitude: Double
    public let accuracy: Double
    public let altitude: Double?
    public let altitudeAccuracy: Double?
    public let heading: Double?
    public let speed: Double?

    public init(
        latitude: Double,
        longitude: Double,
        accuracy: Double = 0,
        altitude: Double? = nil,
        altitudeAccuracy: Double? = nil,
        heading: Double? = nil,
        speed: Double? = nil
    ) {
        self.latitude = latitude
        self.longitude = longitude
        self.accuracy = accuracy
        self.altitude = altitude
        self.altitudeAccuracy = altitudeAccuracy
        self.heading = heading
        self.speed = speed
    }
}

/// Device geolocation capability.
public protocol FyreGeolocationCapability: FyreCapabilityProvider {
    /// `timeout` is how long to wait for a position once the user has allowed it, or `nil` if the page does not say.
    func requestCurrentPosition(highAccuracy: Bool, timeout: Duration?) async throws -> FyreGeolocationCoordinates
}

/// Whether the user lets the app post notifications.
public enum FyreNotificationPermission: String, Sendable, Equatable {
    case granted
    case denied
    /// The user has not decided yet.
    case undetermined
}

/// Local notification capability.
public protocol FyreNotificationCapability: FyreCapabilityProvider {
    func requestPermission() async throws -> FyreNotificationPermission
    /// Replaces an earlier notification with the same `id`. Returns `false` if nobody gets to see it, because the app
    /// is in front and shows no notifications then.
    func post(id: String, title: String, body: String) async throws -> Bool
}

/// Tactile haptics feedback capability.
public protocol FyreHapticsCapability: FyreCapabilityProvider {
    func trigger(kind: String) async throws
}

/// Instantaneous device motion & orientation sample returned by ``FyreMotionCapability``.
public struct FyreDeviceMotionSnapshot: Sendable, Equatable {
    public let accelerationX: Double
    public let accelerationY: Double
    public let accelerationZ: Double
    public let rotationRateAlpha: Double
    public let rotationRateBeta: Double
    public let rotationRateGamma: Double
    public let attitudeRoll: Double
    public let attitudePitch: Double
    public let attitudeYaw: Double
    public let timestamp: Double

    public init(
        accelerationX: Double = 0,
        accelerationY: Double = 0,
        accelerationZ: Double = 0,
        rotationRateAlpha: Double = 0,
        rotationRateBeta: Double = 0,
        rotationRateGamma: Double = 0,
        attitudeRoll: Double = 0,
        attitudePitch: Double = 0,
        attitudeYaw: Double = 0,
        timestamp: Double = 0
    ) {
        self.accelerationX = accelerationX
        self.accelerationY = accelerationY
        self.accelerationZ = accelerationZ
        self.rotationRateAlpha = rotationRateAlpha
        self.rotationRateBeta = rotationRateBeta
        self.rotationRateGamma = rotationRateGamma
        self.attitudeRoll = attitudeRoll
        self.attitudePitch = attitudePitch
        self.attitudeYaw = attitudeYaw
        self.timestamp = timestamp
    }
}

/// Device motion & orientation capability (`DeviceMotionEvent` / `DeviceOrientationEvent`).
public protocol FyreMotionCapability: FyreCapabilityProvider {
    func requestCurrentMotion() async throws -> FyreDeviceMotionSnapshot
}

/// Raw image payload fetched by a ``FyreImageResourceFetcher``.
public struct FyreImageFetchResponse: Sendable, Equatable {
    public let data: Data
    public let statusCode: Int?
    /// `false` if the server has sent `Cache-Control: no-store`. Then the next page does not get the file.
    public let mayBeKept: Bool

    public init(data: Data, statusCode: Int? = nil, mayBeKept: Bool = true) {
        self.data = data
        self.statusCode = statusCode
        self.mayBeKept = mayBeKept
    }
}

/// Fetches raw image bytes for `<AsyncImage>` and native media surfaces.
///
/// Hosts backed by Crane can provide an implementation wired to the browser profile's
/// authenticated network stack (cookies, TLS trust store, proxies); otherwise
/// `FyreSwiftUI` falls back to its built-in `URLSession` fetcher.
public protocol FyreImageResourceFetcher: Sendable {
    /// `page` is the address of the page that shows the image. The address of the image has passed the check for it. Only
    /// the fetcher can refuse a server whose name leads into the network of the user, unless it is the one of the page.
    ///
    /// Each page asks for its images and 3D models, also for those that the client still has from the page before. So the
    /// fetcher should have an HTTP cache. Like the client, it has to keep the files of each origin apart.
    ///
    /// An error means that no answer came, so the page keeps an image that it still has. If the server has no image, for example with
    /// the status 404, return its answer, whatever is in it.
    func fetchImageData(from url: URL, for page: URL?, maxBytes: Int) async throws -> FyreImageFetchResponse
}

/// Raw font payload fetched by a ``FyreFontResourceFetcher``.
public struct FyreFontFetchResponse: Sendable, Equatable {
    public let data: Data
    public let statusCode: Int?
    /// `false` if the server has sent `Cache-Control: no-store`. Then the next page does not get the file.
    public let mayBeKept: Bool

    public init(data: Data, statusCode: Int? = nil, mayBeKept: Bool = true) {
        self.data = data
        self.statusCode = statusCode
        self.mayBeKept = mayBeKept
    }
}

/// Fetches raw font bytes (`.ttf`, `.otf`, `.ttc`) for remote `@font-face` / `<FontFace>` declarations.
///
/// Hosts backed by Crane can supply an implementation wired to the browser profile's authenticated
/// HTTP stack (and WOFF/WOFF2 decoder); otherwise `FyreSwiftUI` falls back to its built-in
/// `URLSession` streaming fetcher.
public protocol FyreFontResourceFetcher: Sendable {
    /// `page` is the address of the page that uses the font. As for an image, each page asks, and the fetcher refuses a
    /// server whose name leads into the network of the user, unless it is the one of the page, and keeps the files of each
    /// origin apart. An error means that no answer came, and the answer of a server without the font is no error.
    func fetchFontData(from url: URL, for page: URL?, maxBytes: Int) async throws -> FyreFontFetchResponse
}

/// Configuration for starting an embedded DevTools / MCP server in development builds.
public struct FyreDevToolsOptions: Sendable, Equatable {
    public var enabled: Bool
    public var host: String
    public var port: UInt16
    public var enableMCP: Bool
    public var mcpPort: UInt16

    public static let disabled = FyreDevToolsOptions(enabled: false)
    public static let standard = FyreDevToolsOptions()

    public init(
        enabled: Bool = true,
        host: String = "127.0.0.1",
        port: UInt16 = 9222,
        enableMCP: Bool = false,
        mcpPort: UInt16 = 0
    ) {
        self.enabled = enabled
        self.host = host
        self.port = port
        self.enableMCP = enableMCP
        self.mcpPort = mcpPort
    }
}

/// Active connection endpoints returned when a host starts its DevTools / MCP server.
public struct FyreDevToolsInfo: Sendable, Equatable {
    public let inspectorURL: URL?
    public let frontendURL: URL?
    public let mcpURL: URL?
    public let port: UInt16

    public init(
        inspectorURL: URL? = nil,
        frontendURL: URL? = nil,
        mcpURL: URL? = nil,
        port: UInt16 = 0
    ) {
        self.inspectorURL = inspectorURL
        self.frontendURL = frontendURL
        self.mcpURL = mcpURL
        self.port = port
    }
}

/// Receives asynchronous render, navigation, dialog, console, and font-face events from a ``FyreEngineHost``.
public protocol FyreHostDelegate: AnyObject, Sendable {
    func hostDidEmitCommit(_ commit: RenderCommit)
    /// The next commit of this tab could not be read. The tab needs a full copy of its page.
    func hostDidFailToReadCommit(tabID: FyreTabID)
    func hostDidEmitNavigation(_ event: FyreNavigationEvent)
    func hostDidRequestDialog(_ request: FyreDialogRequest)
    /// `tabID` is `0` if no page has caused the message.
    func hostDidEmitConsole(tabID: FyreTabID, level: FyreConsoleLevel, message: String)
    func hostDidFailNavigation(tabID: FyreTabID, url: URL, errorDescription: String)
    func hostDidFailNavigation(tabID: FyreTabID, failure: FyreNavigationFailure)
    func hostDidChangeConnectionState(tabID: FyreTabID, state: FyreConnectionState)
    func hostDidDeclareFontFace(_ payload: FyreFontFacePayload)
    func hostDidRequestOpenURL(_ request: FyreOpenURLRequest)
    /// A page calls the app. Answer with ``FyreEngineHost/respondToCall(id:response:)``, exactly once.
    func hostDidRequestCall(_ call: FyreCall)
    /// Nobody waits for the answer to a dialog or a call any more. Close what is shown for it, and send no answer.
    func hostDidCancelRequest(_ request: FyreCancelledRequest)
    /// The engine wants to know where the elements of a tab are. Answer with
    /// ``FyreEngineHost/notifyLayoutUpdated(tabID:)`` once the ``GeometrySnapshot`` is up to date.
    func hostDidRequestMeasurement(tabID: FyreTabID, mode: FyreMeasurementMode)
    /// Whether the page of a tab needs to know where the pointer is. Only then the client reports each element that the
    /// pointer enters or leaves (``FyreInputEvent/hover(nodeID:isHovering:)``). Each new page starts with `false`.
    func hostDidRequestHover(tabID: FyreTabID, isWanted: Bool)
    /// A form was not sent, because some of its controls have a wrong value.
    func hostDidFindInvalidControls(_ invalid: FyreInvalidControls)
    /// A form closes the innermost sheet, cover, popover, inspector, alert or confirmation dialog around it.
    func hostDidRequestDismissal(_ dismissal: FyreDismissal)
    /// Which page can ask before the user leaves it: the first entry that it has in the history. If several can, it is the one
    /// nearest to the user. `entryIndex` is `nil` if none can, as at the start.
    func hostDidChangeBeforeUnload(tabID: FyreTabID, entryIndex: Int?)
    /// A tab is closed, after ``FyreEngineHost/closeTab(_:promptUnload:)`` or because a script has closed its window.
    func hostDidDestroyTab(_ tabID: FyreTabID)
    /// A server has answered with a file, and the page stays as it is. Answer at once with
    /// ``FyreEngineHost/respondToFile(id:destination:)``, because a server does not wait for long.
    func hostDidOfferFile(_ offer: FyreFileOffer)
    /// How much of a file is there. This comes at most ten times a second, and once at the end.
    func hostDidReportFile(_ progress: FyreFileProgress)
}

public extension FyreHostDelegate {
    func hostDidFailToReadCommit(tabID: FyreTabID) {}

    func hostDidDeclareFontFace(_ payload: FyreFontFacePayload) {}

    func hostDidRequestOpenURL(_ request: FyreOpenURLRequest) {}

    func hostDidRequestCall(_ call: FyreCall) {}

    func hostDidCancelRequest(_ request: FyreCancelledRequest) {}

    func hostDidRequestMeasurement(tabID: FyreTabID, mode: FyreMeasurementMode) {}

    func hostDidRequestHover(tabID: FyreTabID, isWanted: Bool) {}

    func hostDidFindInvalidControls(_ invalid: FyreInvalidControls) {}

    func hostDidRequestDismissal(_ dismissal: FyreDismissal) {}

    func hostDidChangeBeforeUnload(tabID: FyreTabID, entryIndex: Int?) {}

    func hostDidDestroyTab(_ tabID: FyreTabID) {}

    func hostDidOfferFile(_ offer: FyreFileOffer) {}

    func hostDidReportFile(_ progress: FyreFileProgress) {}

    func hostDidChangeConnectionState(tabID: FyreTabID, state: FyreConnectionState) {}

    func hostDidFailNavigation(tabID: FyreTabID, failure: FyreNavigationFailure) {
        hostDidFailNavigation(tabID: tabID, url: failure.url, errorDescription: failure.message)
    }
}

/// Errors raised by ``FyreEngineHost`` bridge invocations (manifest registration and DevTools lifecycle).
public enum FyreHostBridgeError: Error, Sendable, Equatable, CustomStringConvertible {
    case unsupported
    case hostShutDown
    case invalidArgument(String)
    case noSuchTab(FyreTabID)
    case parseFailed(String)
    case outOfMemory
    case internalError(String)

    public var description: String {
        switch self {
        case .unsupported:
            return "Operation is not supported by this FyreEngineHost."
        case .hostShutDown:
            return "FyreEngineHost has been shut down."
        case let .invalidArgument(detail):
            return "Invalid host bridge argument: \(detail)"
        case let .noSuchTab(tabID):
            return "No active tab with ID \(tabID)."
        case let .parseFailed(detail):
            return "Host wire payload parse failure: \(detail)"
        case .outOfMemory:
            return "Host engine out of memory."
        case let .internalError(detail):
            return "Internal host engine error: \(detail)"
        }
    }
}

/// An engine that runs the pages, as the client sees it.
///
/// The client calls these methods and gets the answers through ``delegate``, in the order in which they have happened. Whoever leaves out
/// one of them gets an error from the compiler. Only DevTools and the fetchers are optional.
public protocol FyreEngineHost: AnyObject, Sendable {
    /// Reads an address as a browser does it, relative to `page` if it is not complete. Returns `nil` if it is not valid.
    ///
    /// There is one [URL Standard](https://url.spec.whatwg.org/), so every engine has to give the same answer, and which engine gives it
    /// does not matter. The client asks from any thread, also before ``start()``, and refuses each address until there is an engine.
    static func address(_ address: String, relativeTo page: URL?) -> FyreAddress?

    var delegate: (any FyreHostDelegate)? { get set }

    /// Optional host-supplied image resource fetcher (e.g. Crane's cookie-aware network stack).
    var imageResourceFetcher: (any FyreImageResourceFetcher)? { get }

    /// Optional host-supplied remote font fetcher (e.g. Crane's cookie-aware network stack + WOFF2 decoder).
    var fontResourceFetcher: (any FyreFontResourceFetcher)? { get }

    /// Reads a page that the app brings along, such as its screens for when there is no network. `manifest` says which elements have a
    /// value, and in which attribute. The client calls this before ``start()``.
    func parse(_ vml: String, manifest: FyreDialectManifest) throws -> FyreSubtreeNode

    func start() async throws
    func shutdown() async

    /// Starts the host's DevTools / MCP server (if supported by the host) and returns its endpoints.
    func startDevTools(_ options: FyreDevToolsOptions) async throws -> FyreDevToolsInfo?

    /// Stops any active DevTools / MCP server cleanly before ``shutdown()``.
    func stopDevTools() async

    /// The app's own sites, such as `https://app.example`. The engine loads no other site into a tab.
    func setSites(_ sites: [String]) async

    /// Opens a tab whose first request already says what its window looks like. Without a profile, the tab gets
    /// the default one. `isScriptClosable` says that a script can close it with `window.close()`. `geometry` is empty, and the client
    /// fills it from then on.
    func createTab(
        initialURL: URL?,
        profile: FyreClientProfile?,
        isScriptClosable: Bool,
        geometry: GeometrySnapshot
    ) async throws -> FyreTabID
    /// With `promptUnload`, the pages of the tab can ask the user first. If the user wants to stay, nothing happens.
    func closeTab(_ tabID: FyreTabID, promptUnload: Bool) async

    func navigate(tabID: FyreTabID, url: URL) async
    func reload(tabID: FyreTabID) async
    /// Repeats the last navigation that has failed, or reloads the page if none has. `isFromUser` is false if the client
    /// tries it by itself, because the network is back. Then the engine never sends the data of a form again.
    func retry(tabID: FyreTabID, isFromUser: Bool) async
    /// Goes back or forward in the history, by one step or by several, or as far as it can. The user leaves every page that a step
    /// back goes over.
    func goHistory(tabID: FyreTabID, delta: Int) async
    /// Goes to a page that a stack of the client shows, wherever the engine keeps it. `left` has the keys of the pages that no stack
    /// shows any more after that, because the user goes back from them. If the engine has the page no longer, it opens `url`.
    func returnToEntry(tabID: FyreTabID, entryKey: String, url: URL, left: [String]) async
    /// Says that no stack of the client shows this page any more, although the user has not gone back from it.
    func forgetEntry(tabID: FyreTabID, entryKey: String) async
    func requestResync(tabID: FyreTabID) async

    func dispatchInput(tabID: FyreTabID, event: FyreInputEvent) async
    func respondToDialog(requestID: UInt64, response: FyreDialogResponse) async
    func respondToCall(id: UInt64, response: FyreCallResponse) async
    /// Says where the engine writes a ``FyreFileOffer``: nothing is there yet, in a folder for this file alone. Without a
    /// `destination`, the client does not want the file, or no longer. Then the engine deletes what has come.
    func respondToFile(id: UInt64, destination: URL?) async
    /// Loads a file again that has broken off. The engine goes on where it has stopped, if the server still has the same file.
    func retryFile(id: UInt64) async

    func notifyLayoutUpdated(tabID: FyreTabID) async
    func setVisibility(tabID: FyreTabID, visible: Bool) async
    func setViewport(tabID: FyreTabID, metrics: FyreViewportMetrics) async
    func setCSSEnv(tabID: FyreTabID, env: FyreCSSEnv) async
    /// Says what the window of a tab looks like now. The media queries of the tab and the `Accept` header of its
    /// requests come from this. Tab `0` stands for all tabs that open later.
    func setClientProfile(_ profile: FyreClientProfile, tabID: FyreTabID) async
    /// Reports device network reachability updates to the engine
    /// (forwarded by Crane to `navigator.onLine` and `window` `online`/`offline` events).
    func setNetworkReachability(_ reachability: FyreReachabilityState) async
    /// Publishes the native renderer's dialect capability manifest for O(1) local
    /// VSS `@supports (...)` evaluation and memoized signature probes (VSS §9.3).
    func setDialectCapabilities(_ capabilities: FyreDialectCapabilities) async
    /// Registers the complete dialect manifest (custom elements, control-state schemas,
    /// modifiers, native functions, and capability IDs) with the engine host.
    func registerDialectManifest(_ manifest: FyreDialectManifest) async throws
    func notifyMemoryPressure(_ level: FyreMemoryPressureLevel) async
    func flushStorage() async

    func registerCapability(_ provider: any FyreCapabilityProvider) async
    func unregisterCapability(id: String) async
}

public extension FyreEngineHost {
    var imageResourceFetcher: (any FyreImageResourceFetcher)? { nil }
    var fontResourceFetcher: (any FyreFontResourceFetcher)? { nil }

    func startDevTools(_ options: FyreDevToolsOptions) async throws -> FyreDevToolsInfo? { nil }

    func stopDevTools() async {}

    /// Opens a tab that only the user can close, with the default profile unless there is another one.
    func createTab(
        initialURL: URL?, profile: FyreClientProfile? = nil, geometry: GeometrySnapshot
    ) async throws -> FyreTabID {
        try await createTab(initialURL: initialURL, profile: profile, isScriptClosable: false, geometry: geometry)
    }

    /// Closes a tab without asking anybody.
    func closeTab(_ tabID: FyreTabID) async { await closeTab(tabID, promptUnload: false) }

    /// The user goes one page back.
    func goBack(tabID: FyreTabID) async { await goHistory(tabID: tabID, delta: -1) }

    /// The user goes one page forward.
    func goForward(tabID: FyreTabID) async { await goHistory(tabID: tabID, delta: 1) }
}
