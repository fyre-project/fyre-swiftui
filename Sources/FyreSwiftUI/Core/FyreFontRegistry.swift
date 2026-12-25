import CoreText
import CryptoKit
import Foundation
import Observation
import os
import Synchronization
import FyreBridge

/// Errors raised when fetching or registering custom fonts with CoreText via ``FyreFontRegistry``.
public enum FyreFontRegistrationError: Error, LocalizedError, Sendable, Equatable {
    case invalidFileURL(URL)
    case emptyData
    case dataTooLarge(limitBytes: Int)
    case invalidFontData
    case registrationFailed(String)
    case unsupportedScheme(String)
    /// A page may not load from this address, or from the one that the server has redirected to.
    case refusedAddress
    case invalidHTTPStatus(Int)
    case unsupportedFormat(String)
    case transportFailed(String)
    case missingSourceURL
    case missingFamily

    public var errorDescription: String? {
        switch self {
        case .invalidFileURL(let url):
            return "Font URL '\(url.absoluteString)' must be an existing local file URL."
        case .emptyData:
            return "Font data is empty."
        case .dataTooLarge(let limitBytes):
            return "Font data exceeded the maximum allowed size (\(limitBytes) bytes)."
        case .invalidFontData:
            return "Data does not contain valid CoreText font descriptors."
        case .registrationFailed(let reason):
            return "CoreText font registration failed: \(reason)"
        case .unsupportedScheme(let scheme):
            return "Unsupported font URL scheme '\(scheme)'."
        case .refusedAddress:
            return "The font has an address that is not allowed."
        case .invalidHTTPStatus(let status):
            return "Remote font request failed with HTTP status \(status)."
        case .unsupportedFormat(let format):
            return "CoreText cannot register \(format) directly; raw SFNT (.ttf, .otf, .ttc) bytes are required."
        case .transportFailed(let message):
            return "Remote font download failed: \(message)"
        case .missingSourceURL:
            return "Font face descriptor has neither raw data nor a source URL."
        case .missingFamily:
            return "The font has no name."
        }
    }
}

/// Metadata describing a custom font registered in the current process.
public struct FyreRegisteredFont: Sendable, Equatable {
    public let familyNames: [String]
    public let postScriptNames: [String]
    public let fileURL: URL

    /// What Core Text has in front of these names. It is empty for a font of the app.
    var mark = ""

    public init(familyNames: [String], postScriptNames: [String], fileURL: URL) {
        self.familyNames = familyNames
        self.postScriptNames = postScriptNames
        self.fileURL = fileURL
    }
}

private extension FyreRegisteredFont {
    /// The font with the names that it had before `FyreFontNames` has added the mark.
    func removing(_ mark: String) -> FyreRegisteredFont {
        var font = FyreRegisteredFont(
            familyNames: familyNames.map { String($0.dropFirst(mark.count)) },
            postScriptNames: postScriptNames.map { String($0.dropFirst(mark.count)) },
            fileURL: fileURL
        )
        font.mark = mark
        return font
    }
}

/// A font file of a page. Core Text has it for as long as somebody holds one of these.
final class FyreFontFile: Sendable {
    let font: FyreRegisteredFont
    /// Says which file it is. Core Text can have the same one several times, each time with another mark.
    let content: URL
    /// The names in the file, in lower case.
    let names: Set<String>
    fileprivate let origin: String?
    private let registry: FyreFontRegistry

    fileprivate init(_ file: FyreFontRegistry.File, in registry: FyreFontRegistry) {
        font = file.font
        content = file.content
        names = FyreFontRegistry.normalizedFamilies(from: file.font)
        origin = file.origin
        self.registry = registry
    }

    deinit {
        registry.endUse(of: font)
    }
}

/// Loading lifecycle state for a declared remote font family.
public enum FyreFontLoadState: Sendable, Equatable {
    case idle
    case loading(display: FyreFontDisplay)
    case loaded
    case failed(String)
}

/// Resolution result mapping a CSS/VML custom font request to a CoreText font name.
public struct FyreResolvedCustomFont: Sendable, Equatable {
    /// PostScript or family name to pass to `SwiftUI.Font.custom(_:...)`.
    public let coreTextName: String
    /// Whether an explicit CSS `@font-face` / `<FontFace>` alias matched.
    public let matchedAlias: Bool
    /// Whether the matched alias already encodes the requested weight (avoiding synthetic re-bolding).
    public let matchedWeight: Bool
    /// Whether the matched alias already encodes the requested slanted style.
    public let matchedItalic: Bool
    /// Whether `font-display: block` is currently hiding fallback text during the block period.
    public internal(set) var shouldHideForBlockDisplay: Bool

    public init(
        coreTextName: String,
        matchedAlias: Bool,
        matchedWeight: Bool,
        matchedItalic: Bool,
        shouldHideForBlockDisplay: Bool
    ) {
        self.coreTextName = coreTextName
        self.matchedAlias = matchedAlias
        self.matchedWeight = matchedWeight
        self.matchedItalic = matchedItalic
        self.shouldHideForBlockDisplay = shouldHideForBlockDisplay
    }
}

/// Limits for remote web fonts.
public struct FyreFontRegistryConfiguration: Sendable, Equatable {
    public var maxDownloadBytes: Int
    public var blockDisplayTimeout: Duration

    public init(maxDownloadBytes: Int = FyreFontRegistry.maxFontBytes, blockDisplayTimeout: Duration = .seconds(3)) {
        self.maxDownloadBytes = max(1, maxDownloadBytes)
        self.blockDisplayTimeout = max(.zero, blockDisplayTimeout)
    }
}

/// Default `URLSession`-backed ``FyreFontResourceFetcher`` enforcing `http`/`https` allowlisting
/// (including across redirects), HTTP 2xx validation, streaming byte caps, and prompt task cancellation.
public final class FyreDefaultFontFetcher: FyreFontResourceFetcher, Sendable {
    private static let sharedClient = StreamingClient(configuration: .fyreDownloads, ownsSession: false, names: .system)

    private let client: StreamingClient
    private let ownsClient: Bool

    internal var debugStreamingClientForTesting: AnyObject { client }

    public init() {
        self.client = Self.sharedClient
        self.ownsClient = false
    }

    public convenience init(configuration: URLSessionConfiguration) {
        self.init(configuration: configuration, names: .system)
    }

    init(configuration: URLSessionConfiguration, names: FyreNameLookup) {
        self.client = StreamingClient(configuration: configuration, ownsSession: true, names: names)
        self.ownsClient = true
    }

    deinit {
        if ownsClient {
            client.invalidate()
        }
    }

    /// Cancels any in-flight tasks and invalidates the underlying custom `URLSession`.
    /// No-op for instances backed by the shared default session.
    public func invalidate() {
        guard ownsClient else { return }
        client.invalidate()
    }

    /// Forgets the files that it has loaded.
    func clearCache() { client.sessions.clearCaches() }

    public func fetchFontData(from url: URL, for page: URL?, maxBytes: Int) async throws -> FyreFontFetchResponse {
        try await fetch(from: url, for: page, maxBytes: maxBytes, unlessSameAs: nil).response
    }

    /// The status is 304 if the server still has the file of `version`.
    fileprivate func fetch(
        from url: URL, for page: URL?, maxBytes: Int, unlessSameAs version: FyreFileVersion?
    ) async throws -> (response: FyreFontFetchResponse, task: URLSessionTask) {
        guard url.isWebsite else {
            throw FyreFontRegistrationError.unsupportedScheme(url.scheme?.lowercased() ?? "")
        }
        guard maxBytes > 0 else {
            throw FyreFontRegistrationError.dataTooLarge(limitBytes: 0)
        }
        return try await client.fetch(url: url, for: page, maxBytes: maxBytes, unlessSameAs: version)
    }

    /// Weak-referencing `URLSessionDataDelegate` trampoline that breaks the strong
    /// `URLSession -> delegate -> URLSession` retain cycle on custom-configured fetchers.
    private final class DelegateTrampoline: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        weak var owner: StreamingClient?

        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) {
            guard let owner else {
                completionHandler(nil)
                return
            }
            owner.handleRedirection(task: task, newRequest: request, completionHandler: completionHandler)
        }

        func urlSession(
            _ session: URLSession,
            dataTask: URLSessionDataTask,
            didReceive response: URLResponse,
            completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
        ) {
            guard let owner else {
                completionHandler(.cancel)
                return
            }
            owner.handleResponse(dataTask: dataTask, response: response, completionHandler: completionHandler)
        }

        func urlSession(
            _ session: URLSession,
            dataTask: URLSessionDataTask,
            didReceive data: Data
        ) {
            guard let owner else {
                dataTask.cancel()
                return
            }
            owner.handleData(dataTask: dataTask, data: data)
        }

        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            didCompleteWithError error: (any Error)?
        ) {
            owner?.handleCompletion(task: task, error: error)
        }

        func urlSession(_ session: URLSession, didBecomeInvalidWithError error: (any Error)?) {
            owner?.handleSessionInvalidated()
        }
    }

    private final class StreamingClient: @unchecked Sendable {
        private struct ActiveTransfer {
            let page: URL?
            let maxBytes: Int
            let version: FyreFileVersion?
            var statusCode: Int?
            var data: Data = Data()
            var failure: (any Error)?
            var continuation: CheckedContinuation<FyreFontFetchResponse, any Error>?
        }

        private let lock = Mutex<[URLSessionTask: ActiveTransfer]>([:])
        private let ownsSession: Bool
        let sessions: FyreSiteSessions
        private let names: FyreNameLookup

        init(configuration: URLSessionConfiguration, ownsSession: Bool, names: FyreNameLookup) {
            self.ownsSession = ownsSession
            self.names = names
            let trampoline = DelegateTrampoline()
            self.sessions = FyreSiteSessions(configuration: configuration, delegate: trampoline)
            trampoline.owner = self
        }

        deinit {
            if ownsSession {
                invalidate()
            }
        }

        func invalidate() {
            guard ownsSession else { return }
            sessions.invalidateAndCancel()
            handleSessionInvalidated()
        }

        func fetch(
            url: URL, for page: URL?, maxBytes: Int, unlessSameAs version: FyreFileVersion?
        ) async throws -> (response: FyreFontFetchResponse, task: URLSessionTask) {
            guard await FyreNode.canLoad(from: url, on: page, names: names) else { throw FyreFontRegistrationError.refusedAddress }
            try Task.checkCancellation()

            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.cachePolicy = .useProtocolCachePolicy
            request.setValue("font/ttf, font/otf, font/sfnt, font/collection, application/octet-stream;q=0.5", forHTTPHeaderField: "Accept")

            request = sessions.request(request, for: page, unlessSameAs: version)
            let task = sessions[page].dataTask(with: request)

            let response: FyreFontFetchResponse = try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    let shouldCancelNow: Bool = lock.withLock { transfers in
                        if Task.isCancelled {
                            return true
                        }
                        transfers[task] = ActiveTransfer(
                            page: page,
                            maxBytes: maxBytes,
                            version: version,
                            continuation: continuation
                        )
                        return false
                    }
                    if shouldCancelNow {
                        task.cancel()
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    task.resume()
                }
            } onCancel: {
                let pending: CheckedContinuation<FyreFontFetchResponse, any Error>? = lock.withLock { transfers in
                    guard var entry = transfers.removeValue(forKey: task) else {
                        return nil
                    }
                    let cont = entry.continuation
                    entry.continuation = nil
                    return cont
                }
                task.cancel()
                pending?.resume(throwing: CancellationError())
            }
            return (response, task)
        }

        func handleRedirection(
            task: URLSessionTask,
            newRequest request: URLRequest,
            completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) {
            let transfer = lock.withLock { $0[task] }
            // Without a page, the app itself has asked for the first address.
            let page = transfer?.page ?? task.originalRequest?.url
            Task { [self] in
                let next = await request.checkedRedirect(on: page, context: .font, names: names)
                if next == nil {
                    lock.withLock { $0[task]?.failure = FyreFontRegistrationError.refusedAddress }
                    // Otherwise the redirect itself counts as the answer.
                    task.cancel()
                }
                completionHandler(next.map { sessions.request($0, for: transfer?.page, unlessSameAs: transfer?.version) })
            }
        }

        func handleResponse(
            dataTask: URLSessionDataTask,
            response: URLResponse,
            completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
        ) {
            var disposition: URLSession.ResponseDisposition = .allow

            lock.withLock { transfers in
                guard var entry = transfers[dataTask] else {
                    disposition = .cancel
                    return
                }
                if let http = response as? HTTPURLResponse {
                    entry.statusCode = http.statusCode
                    if http.statusCode == 304, entry.version != nil {
                        // It is still the same file, so nothing follows.
                        transfers[dataTask] = entry
                        return
                    }
                    if !(200..<300).contains(http.statusCode) {
                        entry.failure = FyreFontRegistrationError.invalidHTTPStatus(http.statusCode)
                        transfers[dataTask] = entry
                        disposition = .cancel
                        return
                    }
                }
                if response.expectedContentLength > 0,
                   response.expectedContentLength > Int64(entry.maxBytes) {
                    entry.failure = FyreFontRegistrationError.dataTooLarge(limitBytes: entry.maxBytes)
                    transfers[dataTask] = entry
                    disposition = .cancel
                    return
                }
                if response.expectedContentLength > 0,
                   response.expectedContentLength <= Int64(min(entry.maxBytes, 4 * 1024 * 1024)) {
                    entry.data.reserveCapacity(Int(response.expectedContentLength))
                }
                transfers[dataTask] = entry
            }

            completionHandler(disposition)
        }

        func handleData(dataTask: URLSessionDataTask, data: Data) {
            let exceeded: Bool = lock.withLock { transfers in
                guard var entry = transfers[dataTask] else {
                    return true
                }
                let projected = entry.data.count.addingReportingOverflow(data.count)
                if projected.overflow || projected.partialValue > entry.maxBytes {
                    entry.failure = FyreFontRegistrationError.dataTooLarge(limitBytes: entry.maxBytes)
                    entry.data.removeAll(keepingCapacity: false)
                    transfers[dataTask] = entry
                    return true
                }
                entry.data.append(data)
                transfers[dataTask] = entry
                return false
            }
            if exceeded {
                dataTask.cancel()
            }
        }

        func handleCompletion(task: URLSessionTask, error: (any Error)?) {
            let entry = lock.withLock { transfers in
                transfers.removeValue(forKey: task)
            }
            guard let entry, let continuation = entry.continuation else {
                return
            }

            if let explicitFailure = entry.failure {
                continuation.resume(throwing: explicitFailure)
                return
            }
            if let error {
                let nsError = error as NSError
                if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
                    continuation.resume(throwing: CancellationError())
                } else {
                    continuation.resume(throwing: FyreFontRegistrationError.transportFailed(error.localizedDescription))
                }
                return
            }
            if entry.data.isEmpty, entry.statusCode != 304 {
                continuation.resume(throwing: FyreFontRegistrationError.emptyData)
                return
            }

            continuation.resume(returning: FyreFontFetchResponse(data: entry.data, statusCode: entry.statusCode))
        }

        func handleSessionInvalidated() {
            let pending: [CheckedContinuation<FyreFontFetchResponse, any Error>] = lock.withLock { transfers in
                let continuations = transfers.values.compactMap(\.continuation)
                transfers.removeAll()
                return continuations
            }
            for continuation in pending {
                continuation.resume(throwing: CancellationError())
            }
        }
    }
}

private extension FyreFontResourceFetcher {
    /// As for an image, only the client's own fetcher asks whether a font is still the same.
    func fetchFile(
        from url: URL, for page: URL?, maxBytes: Int, unlessSameAs version: FyreFileVersion?
    ) async throws -> (data: Data, version: FyreFileVersion) {
        guard let fetcher = self as? FyreDefaultFontFetcher else {
            let data = try await fetchFontData(from: url, for: page, maxBytes: maxBytes).data
            return (data, FyreFileVersion(of: data))
        }
        let (response, task) = try await fetcher.fetch(from: url, for: page, maxBytes: maxBytes, unlessSameAs: version)
        if response.statusCode == 304, let version { return (response.data, version) }
        return (response.data, FyreFileVersion(of: response.data, from: task))
    }
}

/// Per-family `@Observable` slot so registering `"Inter"` invalidates ONLY views referencing `"Inter"`.
@Observable
@MainActor
private final class FontFamilyRevisionSlot {
    @ObservationIgnored private let _$observationRegistrar = FyreObservationRegistrar()

    var revision: UInt64 = 0
}

/// `@MainActor` observation store backing surgical per-family SwiftUI font invalidation.
@Observable
@MainActor
private final class FontObservationStore {
    @ObservationIgnored private let _$observationRegistrar = FyreObservationRegistrar()

    /// A script can give its text a new font name again and again. All names above this number share one slot.
    private static let maxSlots = 1000

    var globalRevision: UInt64 = 0
    @ObservationIgnored private var slots: [String: FontFamilyRevisionSlot] = [:]
    @ObservationIgnored private let sharedSlot = FontFamilyRevisionSlot()

    func slot(for normalizedFamily: String) -> FontFamilyRevisionSlot {
        if let existing = slots[normalizedFamily] {
            return existing
        }
        guard slots.count < Self.maxSlots else { return sharedSlot }
        let created = FontFamilyRevisionSlot()
        slots[normalizedFamily] = created
        return created
    }

    /// Without `families`, all texts look again.
    func bump(families: Set<String>?) {
        globalRevision &+= 1
        let changed = families?.compactMap { slots[$0] } ?? Array(slots.values)
        for slot in changed + [sharedSlot] {
            slot.revision &+= 1
        }
    }
}

/// Lazily constructs and owns `@MainActor` observation state without ever blocking
/// off-main-thread initializers on `DispatchQueue.main.sync`.
private final class FontObservationBox: @unchecked Sendable {
    private var store: FontObservationStore?

    @MainActor
    func getOrCreate() -> FontObservationStore {
        if let store {
            return store
        }
        let created = FontObservationStore()
        self.store = created
        return created
    }

    @MainActor
    func bump(families: Set<String>?) {
        getOrCreate().bump(families: families)
    }
}

/// Thread-safe CoreText process-scoped custom font registry supporting bundled fonts,
/// remote HTTP/HTTPS font downloads, CSS `@font-face` family/weight/style aliasing, and
/// reactive `@Observable` SwiftUI redraws (`font-display: swap`/`block`).
///
/// What the app registers here is there for every page. The fonts of a page itself are in its ``FyrePageFonts``. This
/// registry only holds their files, for as long as a page uses them, and gives none to a page of another origin. Core Text
/// knows them for the whole app, but by names that nobody else can know (see ``FyreFontNames``).
///
/// Only the fetcher knows how long a font is good for. So each page asks for its fonts again, and uses those that are
/// still there in the meantime.
///
/// Uses non-deprecated `CTFontManagerRegisterFontsForURL` and `CTFontManagerCreateFontDescriptorsFromData`
/// across all five Apple platforms (iOS, macOS, tvOS, watchOS, visionOS), deduplicating repeated
/// registrations and reporting failures through ``FyreDiagnostics``.
public final class FyreFontRegistry: Sendable {
    public static let maxFontBytes = 16 * 1024 * 1024

    /// A font that a name stands for.
    struct AliasEntry: Sendable, Equatable {
        let weight: FyreFontWeight
        let style: FyreFontStyle
        /// The name in Core Text.
        let postScriptName: String

        /// Adds this font, in place of one with the same weight and style.
        func add(to entries: inout [AliasEntry]) {
            entries.removeAll { $0.weight == weight && $0.style == style }
            entries.append(self)
        }
    }

    /// A font file that Core Text has.
    fileprivate struct File: Sendable {
        /// The same file can have several addresses. A script can even give it a new one again and again.
        static let maxAddresses = 10

        let font: FyreRegisteredFont
        /// Says which file it is. It is also there, unless it shares its mark with other files.
        let content: URL
        /// Only pages of this origin can use it. The app itself has none, and its files stay.
        let origin: String?
        /// Whether this registry has written the file.
        let isTemporary: Bool
        /// Whether Core Text has taken it from this registry, and not from somebody else before.
        let isRegistered: Bool
        /// When each server was asked last, and has answered or not. `version` says how it knows the file again.
        var addresses: [(download: FyreDownload, time: ContinuousClock.Instant, version: FyreFileVersion?)] = []
        /// How many ``FyreFontFile`` there are.
        var uses = 0

        /// With `start`, an answer that is older does not count, unless the font is in the address itself.
        func isFrom(_ download: FyreDownload, since start: ContinuousClock.Instant? = nil) -> Bool {
            addresses.contains { $0.download == download && ($0.time >= start ?? $0.time || download.url.isDataURL) }
        }

        func version(from download: FyreDownload) -> FyreFileVersion? {
            addresses.first { $0.download == download }?.version
        }
    }

    private struct InFlightLoad: Sendable {
        let id: UUID
        let task: Task<FyreFontFile, any Error>
        var activeWaiters: Int
    }

    private struct ActiveBlockLoad: Sendable {
        var activeCount: Int
        var deadline: ContinuousClock.Instant
        var timeoutTask: Task<Void, Never>?
    }

    private struct State: Sendable {
        /// In the order in which they have come.
        var files: [File] = []
        var inFlight: [FyreDownload: InFlightLoad] = [:]

        // The names of the app's own fonts. A page keeps those of its fonts itself.
        var registeredFamilyNames: Set<String> = []
        var registeredPostScriptNames: Set<String> = []
        var aliases: [String: [AliasEntry]] = [:]
        var loadStates: [String: FyreFontLoadState] = [:]
        var activeBlockLoads: [String: ActiveBlockLoad] = [:]

        /// Finds a file, and counts one more ``FyreFontFile`` for it.
        mutating func useFile(where isWanted: (File) -> Bool) -> File? {
            guard let index = files.firstIndex(where: isWanted) else { return nil }
            files[index].uses += 1
            return files[index]
        }

        /// Notes which font is at an address now, or that there is none. The next page that wants it from there gets it at
        /// once.
        mutating func remember(_ font: FyreRegisteredFont?, at download: FyreDownload, version: FyreFileVersion? = nil) {
            for index in files.indices {
                files[index].addresses.removeAll { $0.download == download }
                if files[index].font.fileURL == font?.fileURL {
                    files[index].addresses = files[index].addresses.suffix(File.maxAddresses - 1) + [(download, .now, version)]
                }
            }
        }

        /// Takes the downloads of the app itself out. A page ends its own ones.
        mutating func removeDownloadsOfApp() -> [Task<FyreFontFile, any Error>] {
            let downloads = inFlight.filter { $0.key.origin == nil }
            for download in downloads.keys { inFlight[download] = nil }
            return downloads.values.map(\.task)
        }
    }

    private static let hexDigits: [UInt8] = Array("0123456789abcdef".utf8)

    /// Never let go of a ``FyreFontFile`` while holding this. It needs the lock, too.
    private let state: Mutex<State>
    /// Two pages of one origin can get the same font at the same time, or one while another one lets go of it.
    private let registration = Mutex(())
    private let fetcher: any FyreFontResourceFetcher
    private let configuration: FyreFontRegistryConfiguration
    private let tempDirectory: URL
    private let observerBox = FontObservationBox()

    public init(
        fetcher: any FyreFontResourceFetcher = FyreDefaultFontFetcher(),
        configuration: FyreFontRegistryConfiguration = FyreFontRegistryConfiguration()
    ) {
        self.state = Mutex(State())
        self.fetcher = fetcher
        self.configuration = configuration
        self.tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("dev.fyre.crane.fonts", isDirectory: true)
            .appendingPathComponent("\(getpid())-\(UUID().uuidString)", isDirectory: true)
    }

    deinit {
        unregisterFiles { _ in true }
        try? FileManager.default.removeItem(at: tempDirectory)
    }

    // MARK: - Reactive Observation (@MainActor)

    /// Global revision bumped whenever any font registers, changes loading state, or unregisters.
    @MainActor
    public var revision: UInt64 {
        observerBox.getOrCreate().globalRevision
    }

    /// Per-family revision read by `FontModifier` / `TextView` so registering a remote font
    /// invalidates ONLY SwiftUI views referencing that CSS family.
    @MainActor
    public func revision(for family: String) -> UInt64 {
        let normalized = Self.normalizeFamily(family)
        guard !normalized.isEmpty else { return 0 }
        return observerBox.getOrCreate().slot(for: normalized).revision
    }

    /// Current loading state for a `family` of the app.
    public func loadState(for family: String) -> FyreFontLoadState {
        state.withLock { $0.loadStates[Self.normalizeFamily(family)] ?? .idle }
    }

    /// For how long a text can stay hidden while its font is on its way (`font-display: block`).
    var blockDisplayTimeout: Duration { configuration.blockDisplayTimeout }

    // MARK: - Local Registration

    /// Registers a local font file (`.ttf`, `.otf`, `.ttc`) for the current process.
    ///
    /// Repeated calls for the same standardized file URL are idempotent.
    @discardableResult
    public func registerFont(at url: URL) throws -> FyreRegisteredFont {
        guard url.isFileURL else {
            reportFailure(
                code: .font001,
                message: "Cannot register non-file font URL '\(url.absoluteString)'.",
                hint: "Pass a local bundle/cache file URL to registerFont(at:), or call loadFont(_:) for remote http/https fonts.",
                address: url
            )
            throw FyreFontRegistrationError.invalidFileURL(url)
        }

        let canonicalURL = url.standardizedFileURL

        if let existing = state.withLock({ $0.files.first { $0.font.fileURL == canonicalURL } }) {
            return existing.font
        }

        guard FileManager.default.fileExists(atPath: canonicalURL.path) else {
            reportFailure(
                code: .font001,
                message: "Font file does not exist at '\(canonicalURL.path)'.",
                hint: "Verify the font resource is included in the app bundle or downloaded before registration."
            )
            throw FyreFontRegistrationError.invalidFileURL(canonicalURL)
        }

        if let headerData = Self.readHeaderBytes(from: canonicalURL),
           let unsupportedFormat = Self.detectUnsupportedContainerFormat(headerData) {
            reportFailure(
                code: .font002,
                message: "Font file '\(canonicalURL.lastPathComponent)' is \(unsupportedFormat), which CoreText cannot register directly.",
                hint: "Serve raw SFNT (.ttf, .otf, .ttc) bytes or decode WOFF/WOFF2 in Crane before registering with CoreText."
            )
            throw FyreFontRegistrationError.unsupportedFormat(unsupportedFormat)
        }

        guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(canonicalURL as CFURL) as? [CTFontDescriptor],
              !descriptors.isEmpty else {
            reportFailure(
                code: .font001,
                message: "Font file '\(canonicalURL.lastPathComponent)' did not contain valid font descriptors.",
                hint: "Ensure the font file is an uncorrupted TTF, OTF, or TTC font."
            )
            throw FyreFontRegistrationError.invalidFontData
        }

        let metadata = Self.extractMetadata(from: descriptors, fileURL: canonicalURL)
        let isRegistered = try registerFileURLWithCoreText(canonicalURL, metadata: metadata)
        record(File(font: metadata, content: canonicalURL, origin: nil, isTemporary: false, isRegistered: isRegistered))
        notifyFamiliesChanged(Self.normalizedFamilies(from: metadata))
        return metadata
    }

    /// Validates raw font bytes (`.ttf`, `.otf`, `.ttc`) with CoreText and registers them for the current process.
    ///
    /// Identical byte buffers are deduplicated via SHA-256 so repeated `@font-face` deliveries
    /// do not write duplicate files or re-register with CoreText.
    @discardableResult
    public func registerFont(data: Data) throws -> FyreRegisteredFont {
        let registered = try register(data, for: nil).font
        notifyFamiliesChanged(Self.normalizedFamilies(from: registered))
        return registered
    }

    /// Registers a font, unless a page of the same origin, or the app itself, has already registered the same file.
    private func register(_ data: Data, for page: URL?, address: URL? = nil) throws -> FyreFontFile {
        try validateFontData(data)
        let origin = page?.origin
        let content = temporaryURL(of: data, for: origin)
        return try registration.withLock { _ in
            if let existing = useFile(where: { $0.font.fileURL == content }) { return existing }
            guard let (file, font) = Self.adding(origin == nil ? "" : Self.newMark(), to: data, at: content) else {
                reportFailure(
                    code: .font001,
                    message: "Rejected invalid font byte payload (\(data.count) bytes) — CoreText found no font descriptors.",
                    hint: "Verify the server returned raw SFNT (.ttf/.otf/.ttc) font bytes rather than an HTML error page.",
                    address: address
                )
                throw FyreFontRegistrationError.invalidFontData
            }
            return try register(file, as: font, content: content, origin: origin)
        }
    }

    /// Puts a file with its mark where Core Text reads it.
    private func register(_ file: Data, as font: FyreRegisteredFont, content: URL, origin: String?) throws -> FyreFontFile {
        do {
            removeFilesOfEndedApps()
            try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
            try file.write(to: font.fileURL, options: .atomic)
        } catch {
            reportFailure(
                code: .font001,
                message: "Failed to stage custom font file: \(error.localizedDescription)",
                hint: "Check available disk space in the app temporary directory."
            )
            throw FyreFontRegistrationError.registrationFailed(error.localizedDescription)
        }

        let isRegistered: Bool
        do {
            isRegistered = try registerFileURLWithCoreText(font.fileURL, metadata: font)
        } catch {
            try? FileManager.default.removeItem(at: font.fileURL)
            throw error
        }
        let entry = File(font: font, content: content, origin: origin, isTemporary: true, isRegistered: isRegistered, uses: 1)
        record(entry)
        return FyreFontFile(entry, in: self)
    }

    /// Where the registry puts a font for Core Text. This also says which font it is, and each origin has files of its own.
    func temporaryURL(of data: Data, for origin: String?) -> URL {
        let digest = Self.sha256Hex(Data("\(origin ?? "") \(Self.sha256Hex(data))".utf8))
        // On a device, `standardizedFileURL` would be another address as soon as the file is there.
        return tempDirectory.appendingPathComponent("\(digest).\(Self.fileExtension(of: data))", isDirectory: false)
    }

    /// A font file with `mark` in front of its names, and its names without it. `nil` if the file is damaged.
    private static func adding(_ mark: String, to data: Data, at fileURL: URL) -> (file: Data, font: FyreRegisteredFont)? {
        guard let file = mark.isEmpty ? data : FyreFontNames.adding(mark, to: data),
              let descriptors = CTFontManagerCreateFontDescriptorsFromData(file as CFData) as? [CTFontDescriptor],
              !descriptors.isEmpty,
              // Core Text could get a name from another place in the file. Then all pages would find the font.
              descriptors.allSatisfy({ names(of: $0).allSatisfy { $0.hasPrefix(mark) } })
        else {
            return nil
        }
        return (file, extractMetadata(from: descriptors, fileURL: fileURL).removing(mark))
    }

    /// Letters that nobody can guess. All marks are 14 letters long.
    private static func newMark() -> String {
        "F" + String(UInt64.random(in: .max / 2 ... .max), radix: 36)
    }

    // MARK: - Fonts That Belong Together

    /// Registers files once more, with one new mark for all of them. Only then Core Text finds the bold one when a stack
    /// around a text is bold.
    ///
    /// No other file gets this mark later. SwiftUI never looks again for a name that it knows, so nobody would notice it.
    func registerFamily(_ files: [FyreFontFile]) async throws -> [FyreFontFile] {
        try registration.withLock { _ in
            if let family = family(files) { return family }
            let mark = Self.newMark()
            return try files.map { file in
                var font = FyreRegisteredFont(
                    familyNames: file.font.familyNames,
                    postScriptNames: file.font.postScriptNames,
                    fileURL: tempDirectory.appendingPathComponent("\(mark)-\(file.content.lastPathComponent)", isDirectory: false)
                )
                font.mark = mark
                let data = FyreFontNames.replacing(file.font.mark, with: mark, in: try Data(contentsOf: file.font.fileURL))
                return try register(data, as: font, content: file.content, origin: file.origin)
            }
        }
    }

    /// The same files with a mark that they share, if Core Text has them like that.
    func family(_ files: [FyreFontFile]) -> [FyreFontFile]? {
        let family = state.withLock { state -> [File]? in
            for mark in state.files.filter({ $0.content == files.first?.content }).map(\.font.mark) {
                let places = files.compactMap { file in
                    state.files.firstIndex { $0.font.mark == mark && $0.content == file.content }
                }
                guard places.count == files.count else { continue }
                for place in places { state.files[place].uses += 1 }
                return places.map { state.files[$0] }
            }
            return nil
        }
        return family?.map { FyreFontFile($0, in: self) }
    }

    // MARK: - Letting Go of a Font

    /// The next page of a site often has the same fonts, so a file stays for another second.
    fileprivate func endUse(of font: FyreRegisteredFont) {
        let isUnused = state.withLock { state in
            guard let index = state.files.firstIndex(where: { $0.font.fileURL == font.fileURL }) else { return false }
            state.files[index].uses -= 1
            return state.files[index].uses == 0 && state.files[index].origin != nil
        }
        guard isUnused else { return }
        Task.detached { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            self?.unregisterFiles { $0.font.fileURL == font.fileURL && $0.uses == 0 }
        }
    }

    private func unregisterFiles(where isUnwanted: (File) -> Bool) {
        registration.withLock { _ in
            let files = state.withLock { state in
                let files = state.files.filter(isUnwanted)
                state.files.removeAll(where: isUnwanted)
                return files
            }
            for file in files {
                if file.isRegistered { CTFontManagerUnregisterFontsForURL(file.font.fileURL as CFURL, .process, nil) }
                if file.isTemporary { try? FileManager.default.removeItem(at: file.font.fileURL) }
            }
        }
    }

    /// An app that ends leaves its files behind. The name of each folder starts with the number of its process.
    private func removeFilesOfEndedApps() {
        let files = FileManager.default
        guard !files.fileExists(atPath: tempDirectory.path) else { return }
        for name in (try? files.contentsOfDirectory(atPath: tempDirectory.deletingLastPathComponent().path)) ?? [] {
            if let process = pid_t(name.prefix { $0 != "-" }), kill(process, 0) != 0, errno == ESRCH {
                try? files.removeItem(at: tempDirectory.deletingLastPathComponent().appendingPathComponent(name))
            }
        }
    }

    // MARK: - CSS @font-face & Remote Web Font Loading

    /// Loads a remote `https://` font (or validated `data:font/...;base64,...` URI)
    /// described by `descriptor`, registers it with CoreText, binds the CSS family alias, and
    /// reactively notifies SwiftUI views referencing `descriptor.family`.
    ///
    /// Rejects `file://` and all other local/unsafe schemes; use ``registerFont(at:)`` for trusted bundled fonts.
    ///
    /// The font belongs to the app itself and is there for every page. No name of a server may lead into the network of the
    /// user.
    @discardableResult
    public func loadFont(_ descriptor: FyreFontFaceDescriptor) async throws -> FyreRegisteredFont {
        let url = try address(of: descriptor)
        if let font = try localFile(at: url, of: descriptor.family, for: nil, since: nil)?.font {
            bindAlias(for: descriptor, registered: font)
            return font
        }

        let family = Self.normalizeFamily(descriptor.family)
        let startedBlockDisplay = beginLoadingState(for: family, display: descriptor.display)
        if startedBlockDisplay {
            notifyFamiliesChanged([family])
        }
        do {
            let font = try await download(url, for: nil, since: nil).font
            bindAlias(for: descriptor, registered: font)
            endLoadingState(for: family, display: descriptor.display)
            return font
        } catch {
            let failedState: FyreFontLoadState = (error is CancellationError)
                ? .idle
                : .failed(error.localizedDescription)
            endLoadingState(for: family, display: descriptor.display, outcome: failedState)
            notifyFamiliesChanged([family])
            throw error
        }
    }

    /// The file from an address, or the one that is at ``temporaryURL(of:for:)``, if a page of the same origin has it already.
    ///
    /// With `start`, its server has to have answered since then.
    func fileInUse(at url: URL?, on page: URL, since start: ContinuousClock.Instant? = nil) -> FyreFontFile? {
        guard let url else { return nil }
        let download = FyreDownload(url, for: page)
        return useFile { $0.font.fileURL == url || $0.isFrom(download, since: start) }
    }

    /// Loads the file of a font for `page`, which has begun at `start`. The address of the font has passed the check for it.
    func loadFile(
        for payload: FyreFontFacePayload, on page: URL, since start: ContinuousClock.Instant? = nil
    ) async throws -> FyreFontFile {
        // The page may want another font by now.
        try Task.checkCancellation()
        if let data = payload.data { return try register(data, for: page) }
        let url = try address(of: payload.descriptor)
        if let file = try localFile(at: url, of: payload.descriptor.family, for: page, since: start) { return file }
        return try await download(url, for: page, since: start)
    }

    private func useFile(where isWanted: (File) -> Bool) -> FyreFontFile? {
        state.withLock { $0.useFile(where: isWanted) }.map { FyreFontFile($0, in: self) }
    }

    private func address(of descriptor: FyreFontFaceDescriptor) throws -> URL {
        guard let url = descriptor.sourceURL else {
            reportFailure(
                code: .font001,
                message: "The font '\(descriptor.family)' has no address.",
                hint: "Give it a src with an https:// address."
            )
            throw FyreFontRegistrationError.missingSourceURL
        }
        guard url.isWebsite || (url.isDataURL && FyreNode.sanitizedURL(from: url.absoluteString, context: .font) != nil) else {
            let scheme = url.scheme?.lowercased() ?? ""
            reportFailure(
                code: .font001,
                message: "Rejected font URL '\(url.absoluteString)' with unsupported or unsafe scheme '\(scheme)'.",
                hint: "Use an https:// URL for remote fonts, or registerFont(at:) for trusted bundled fonts.",
                address: url
            )
            throw FyreFontRegistrationError.unsupportedScheme(scheme)
        }
        return url
    }

    /// A file that needs no download: somebody uses it, or it is in the address itself.
    private func localFile(
        at url: URL, of family: String, for page: URL?, since start: ContinuousClock.Instant?
    ) throws -> FyreFontFile? {
        let download = FyreDownload(url, for: page)
        if let file = useFile(where: { $0.isFrom(download, since: start) }) { return file }
        guard url.isDataURL else { return nil }
        guard let data = Self.data(in: url), !data.isEmpty else {
            reportFailure(
                code: .font001,
                message: "The data: address of the font '\(family)' holds no font.",
                hint: "Write the font file in Base64: data:font/ttf;base64,…",
                address: url
            )
            throw FyreFontRegistrationError.invalidFontData
        }
        let file = try register(data, for: page)
        state.withLock { $0.remember(file.font, at: download) }
        return file
    }

    /// Pages that ask for the same address at the same time share the download.
    private func download(
        _ url: URL, for page: URL?, since start: ContinuousClock.Instant?
    ) async throws -> FyreFontFile {
        let download = FyreDownload(url, for: page)
        switch acquireOrCreateInFlightLoad(download, page: page, since: start) {
        case .alreadyRegistered(let file):
            return file
        case .inFlight(let entryID, let task):
            return try await withTaskCancellationHandler {
                try await task.valueUnlessCancelled
            } onCancel: {
                self.releaseInFlightWaiter(for: download, entryID: entryID)
            }
        }
    }

    /// Manually associates a CSS `font-family` alias + weight/style with an already-registered font of the app.
    public func bindAlias(for descriptor: FyreFontFaceDescriptor, registered: FyreRegisteredFont) {
        let family = Self.normalizeFamily(descriptor.family)
        guard !family.isEmpty,
              let postScriptName = Self.selectBestPostScriptName(
                from: registered,
                weight: descriptor.weight,
                style: descriptor.style
              ) else {
            return
        }

        let entry = AliasEntry(weight: descriptor.weight, style: descriptor.style, postScriptName: postScriptName)
        state.withLock { state in
            entry.add(to: &state.aliases[family, default: []])
            state.loadStates[family] = .loaded
            state.registeredFamilyNames.insert(descriptor.family)
        }
        notifyFamiliesChanged(Self.normalizedFamilies(from: registered).union([family]))
    }

    /// Resolves a CSS/VML custom font family + weight/italic request to the best registered
    /// CoreText PostScript name following CSS Fonts Level 4 weight & style matching.
    ///
    /// It only finds the fonts of the app itself. Any other name stays as it is, and leads to a font of the system or the
    /// app, or to none.
    public func resolveCustomFont(
        family: String,
        weight: FyreFontWeight = .regular,
        isItalic: Bool = false
    ) -> FyreResolvedCustomFont {
        let name = Self.normalizeFamily(family)
        return state.withLock { state in
            if let faces = state.aliases[name] {
                return Self.resolvedFont(in: faces, weight: weight, isItalic: isItalic)
            }
            let block = state.activeBlockLoads[name]
            return FyreResolvedCustomFont(
                coreTextName: family,
                matchedAlias: false,
                matchedWeight: false,
                matchedItalic: false,
                shouldHideForBlockDisplay: block.map { $0.activeCount > 0 && ContinuousClock.now < $0.deadline } ?? false
            )
        }
    }

    static func resolvedFont(in faces: [AliasEntry], weight: FyreFontWeight, isItalic: Bool) -> FyreResolvedCustomFont {
        let best = matchCSSAlias(in: faces, targetWeight: weight, targetItalic: isItalic)
        return FyreResolvedCustomFont(
            coreTextName: best.postScriptName,
            matchedAlias: true,
            matchedWeight: best.weight == weight,
            matchedItalic: best.style.isSlanted == isItalic,
            shouldHideForBlockDisplay: false
        )
    }

    /// Returns the family names (including CSS aliases) of the fonts that the app itself has registered.
    public var registeredFamilyNames: Set<String> {
        state.withLock { $0.registeredFamilyNames }
    }

    /// Returns the PostScript names of the fonts that the app itself has registered.
    public var registeredPostScriptNames: Set<String> {
        state.withLock { $0.registeredPostScriptNames }
    }

    /// Number of font files currently registered through this registry.
    public var registeredFontCount: Int {
        state.withLock { $0.files.count }
    }

    /// Returns whether the app itself has registered a font with `familyName` (exact or CSS alias, case-insensitive).
    public func isRegistered(familyName: String) -> Bool {
        let family = Self.normalizeFamily(familyName)
        return state.withLock { $0.registeredFamilyNames.contains(familyName) || $0.aliases[family] != nil }
    }

    /// Forgets what nobody uses at the moment.
    func clearCache() {
        (fetcher as? FyreDefaultFontFetcher)?.clearCache()
    }

    /// Unregisters all fonts that the app has registered through this instance, and cancels its downloads. The fonts of a
    /// page go with their page.
    public func unregisterAll() {
        let (downloads, timers) = state.withLock { state in
            let timers = state.activeBlockLoads.values.compactMap(\.timeoutTask)
            state.registeredFamilyNames.removeAll(keepingCapacity: false)
            state.registeredPostScriptNames.removeAll(keepingCapacity: false)
            state.aliases.removeAll(keepingCapacity: false)
            state.loadStates.removeAll(keepingCapacity: false)
            state.activeBlockLoads.removeAll(keepingCapacity: false)
            return (state.removeDownloadsOfApp(), timers)
        }
        for download in downloads {
            download.cancel()
        }
        for timer in timers {
            timer.cancel()
        }
        unregisterFiles { $0.origin == nil }
        notifyFamiliesChanged(nil)
    }

    // MARK: - In-Flight Coalescing

    private enum AcquiredFontLoad {
        case alreadyRegistered(FyreFontFile)
        case inFlight(UUID, Task<FyreFontFile, any Error>)
    }

    private func acquireOrCreateInFlightLoad(
        _ download: FyreDownload, page: URL?, since start: ContinuousClock.Instant?
    ) -> AcquiredFontLoad {
        state.withLock { state in
            // Re-check registered cache inside the same lock as inFlight to eliminate
            // the TOCTOU race where an earlier fetch finished between fast-path check and acquire.
            if let existing = state.useFile(where: { $0.isFrom(download, since: start) }) {
                return .alreadyRegistered(FyreFontFile(existing, in: self))
            }
            if var existing = state.inFlight[download] {
                existing.activeWaiters += 1
                state.inFlight[download] = existing
                return .inFlight(existing.id, existing.task)
            }

            let entryID = UUID()

            let task = Task.detached(priority: .userInitiated) { [weak self] () throws -> FyreFontFile in
                guard let self else { throw CancellationError() }
                do {
                    let (file, version) = try await self.fetchFile(download, for: page)
                    self.completeInFlightLoad(download, entryID: entryID, result: .success(file), version: version)
                    return file
                } catch {
                    self.completeInFlightLoad(download, entryID: entryID, result: .failure(error))
                    throw error
                }
            }

            state.inFlight[download] = InFlightLoad(id: entryID, task: task, activeWaiters: 1)
            return .inFlight(entryID, task)
        }
    }

    /// The file that is at an address now. If the registry still has it, the server does not have to send it again.
    private func fetchFile(_ download: FyreDownload, for page: URL?) async throws -> (FyreFontFile, FyreFileVersion) {
        let old = knownFile(from: download)
        let (data, version) = try await fetchData(from: download.url, for: page, unlessSameAs: old?.version)
        try Task.checkCancellation()
        if let old, old.version.digest == version.digest { return (old.file, version) }
        return (try register(data, for: page, address: download.url), version)
    }

    /// The file from an address, if its server can say whether it still has the same one.
    private func knownFile(from download: FyreDownload) -> (file: FyreFontFile, version: FyreFileVersion)? {
        let known = state.withLock { state -> (file: File, version: FyreFileVersion)? in
            let version = state.files.first { $0.isFrom(download) }?.version(from: download)
            guard let version, version.source != nil else { return nil }
            return state.useFile { $0.isFrom(download) }.map { ($0, version) }
        }
        return known.map { (FyreFontFile($0.file, in: self), $0.version) }
    }

    private func fetchData(
        from url: URL, for page: URL?, unlessSameAs version: FyreFileVersion?
    ) async throws -> (data: Data, version: FyreFileVersion) {
        do {
            return try await fetcher.fetchFile(
                from: url, for: page, maxBytes: configuration.maxDownloadBytes, unlessSameAs: version
            )
        } catch {
            // Without an answer, a page keeps the font that is still there.
            let isMissing = error.isAnswer || useFile { $0.isFrom(FyreDownload(url, for: page)) } == nil
            if !Task.isCancelled, isMissing {
                reportFailure(
                    code: .font001,
                    message: "Could not download the font '\(url.lastPathComponent)': \(error.localizedDescription)",
                    hint: "Check that the address leads to a .ttf, .otf or .ttc file.",
                    address: url
                )
            }
            throw error
        }
    }

    /// The content of a `data:` address.
    private static func data(in url: URL) -> Data? {
        let parts = url.absoluteString.split(separator: ",", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, let content = parts[1].removingPercentEncoding else { return nil }
        return parts[0].lowercased().contains(";base64")
            ? Data(base64Encoded: content, options: .ignoreUnknownCharacters)
            : Data(content.utf8)
    }

    private func releaseInFlightWaiter(for download: FyreDownload, entryID: UUID) {
        let taskToCancel: Task<FyreFontFile, any Error>? = state.withLock { state in
            guard var entry = state.inFlight[download], entry.id == entryID else {
                return nil
            }
            entry.activeWaiters -= 1
            if entry.activeWaiters <= 0 {
                state.inFlight.removeValue(forKey: download)
                return entry.task
            }
            state.inFlight[download] = entry
            return nil
        }
        taskToCancel?.cancel()
    }

    private func completeInFlightLoad(
        _ download: FyreDownload, entryID: UUID, result: Result<FyreFontFile, any Error>, version: FyreFileVersion? = nil
    ) {
        state.withLock { state in
            if state.inFlight[download]?.id == entryID {
                state.inFlight.removeValue(forKey: download)
            }
            switch result {
            case .success(let file):
                state.remember(file.font, at: download, version: version)
            case .failure(let error) where !Task.isCancelled:
                let old = state.files.first { $0.isFrom(download) }
                state.remember(error.isAnswer ? nil : old?.font, at: download, version: old?.version(from: download))
            case .failure:
                break
            }
        }
    }

    // MARK: - Block Display Lifecycle

    private func beginLoadingState(for family: String, display: FyreFontDisplay) -> Bool {
        guard !family.isEmpty else { return false }
        let blockTimeout = configuration.blockDisplayTimeout
        return state.withLock { state in
            if state.aliases[family] != nil {
                return false
            }
            state.loadStates[family] = .loading(display: display)
            guard display == .block, blockTimeout > .zero else {
                return false
            }

            let deadline = ContinuousClock.now.advanced(by: blockTimeout)
            if var existing = state.activeBlockLoads[family] {
                existing.activeCount += 1
                existing.deadline = max(existing.deadline, deadline)
                state.activeBlockLoads[family] = existing
                return false
            }

            let timeoutTask = Task { [weak self] in
                try? await Task.sleep(for: blockTimeout)
                guard !Task.isCancelled, let self else { return }
                self.notifyFamiliesChanged([family])
            }
            state.activeBlockLoads[family] = ActiveBlockLoad(
                activeCount: 1,
                deadline: deadline,
                timeoutTask: timeoutTask
            )
            return true
        }
    }

    /// `outcome` is for a family that got no font. Only `bindAlias` makes a family `.loaded`, together with its name.
    private func endLoadingState(
        for family: String,
        display: FyreFontDisplay,
        outcome: FyreFontLoadState = .idle
    ) {
        guard !family.isEmpty else { return }
        let taskToCancel: Task<Void, Never>? = state.withLock { state in
            if state.aliases[family] == nil {
                state.loadStates[family] = outcome
            }
            guard display == .block, var active = state.activeBlockLoads[family] else {
                return nil
            }
            active.activeCount -= 1
            if active.activeCount <= 0 {
                state.activeBlockLoads.removeValue(forKey: family)
                return active.timeoutTask
            }
            state.activeBlockLoads[family] = active
            return nil
        }
        taskToCancel?.cancel()
    }

    // MARK: - Validation, CoreText Registration & CSS Matching

    private func validateFontData(_ data: Data) throws {
        guard !data.isEmpty else {
            reportFailure(
                code: .font001,
                message: "Ignored empty font data payload.",
                hint: "Ensure the font resource completed downloading before registering it."
            )
            throw FyreFontRegistrationError.emptyData
        }
        guard data.count <= configuration.maxDownloadBytes else {
            reportFailure(
                code: .font001,
                message: "Rejected font payload of \(data.count) bytes (limit: \(configuration.maxDownloadBytes) bytes).",
                hint: "Subset large custom web fonts before serving."
            )
            throw FyreFontRegistrationError.dataTooLarge(limitBytes: configuration.maxDownloadBytes)
        }
        if let unsupportedFormat = Self.detectUnsupportedContainerFormat(data) {
            reportFailure(
                code: .font002,
                message: "Rejected \(unsupportedFormat) font payload — CoreText cannot register \(unsupportedFormat) directly.",
                hint: "Serve raw SFNT (.ttf, .otf, .ttc) bytes or let Crane decompress WOFF/WOFF2 before passing bytes to FyreFontRegistry."
            )
            throw FyreFontRegistrationError.unsupportedFormat(unsupportedFormat)
        }
    }

    private static func detectUnsupportedContainerFormat(_ data: Data) -> String? {
        guard data.count >= 4 else { return nil }
        let b0 = data[data.startIndex]
        let b1 = data[data.index(data.startIndex, offsetBy: 1)]
        let b2 = data[data.index(data.startIndex, offsetBy: 2)]
        let b3 = data[data.index(data.startIndex, offsetBy: 3)]
        // 'wOFF' = 0x77 0x4F 0x46 0x46
        if b0 == 0x77, b1 == 0x4F, b2 == 0x46, b3 == 0x46 {
            return "WOFF"
        }
        // 'wOF2' = 0x77 0x4F 0x46 0x32
        if b0 == 0x77, b1 == 0x4F, b2 == 0x46, b3 == 0x32 {
            return "WOFF2"
        }
        return nil
    }

    private static func readHeaderBytes(from fileURL: URL) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else { return nil }
        defer { try? handle.close() }
        return try? handle.read(upToCount: 4)
    }

    /// Registers `fileURL` with CoreText for the current process.
    ///
    /// Returns `true` when CoreText registered `fileURL` directly, or `false` when every face
    /// in `metadata` was already registered in the system/process catalog (for example on iOS/tvOS/
    /// watchOS/visionOS where `libGSFont.dylib` rejects duplicate copies of installed system fonts).
    private func registerFileURLWithCoreText(
        _ fileURL: URL,
        metadata: FyreRegisteredFont
    ) throws -> Bool {
        var cfError: Unmanaged<CFError>?
        let succeeded = CTFontManagerRegisterFontsForURL(fileURL as CFURL, .process, &cfError)
        if succeeded {
            FyreLoggers.media.debug("Registered custom font at \(fileURL.lastPathComponent, privacy: .public)")
            return true
        }

        if let error = cfError?.takeRetainedValue() {
            let domain = CFErrorGetDomain(error) as String?
            let code = CFErrorGetCode(error)
            if domain == (kCTFontManagerErrorDomain as String),
               code == CTFontManagerError.alreadyRegistered.rawValue
                || code == CTFontManagerError.duplicatedName.rawValue {
                return false
            }
            // On iOS/tvOS/watchOS/visionOS, libGSFont.dylib reports generic registrationFailed
            // ("Font registration was unsuccessful.") when the font's PostScript names already
            // exist in the system or process catalog. Verify all extracted faces resolve before
            // treating the duplicate as an idempotent success.
            if Self.allNamesResolvableInCoreText(of: metadata) {
                FyreLoggers.media.debug(
                    "Font '\(fileURL.lastPathComponent, privacy: .public)' already available in CoreText (\(metadata.postScriptNames.joined(separator: ", "), privacy: .private))."
                )
                return false
            }
            let description = (CFErrorCopyDescription(error) as String?) ?? "CoreText error \(code)"
            reportFailure(
                code: .font001,
                message: "CoreText failed to register '\(fileURL.lastPathComponent)': \(description)",
                hint: "Confirm the font format is supported by CoreText on this Apple platform (.ttf, .otf, .ttc)."
            )
            throw FyreFontRegistrationError.registrationFailed(description)
        }

        if Self.allNamesResolvableInCoreText(of: metadata) {
            return false
        }

        reportFailure(
            code: .font001,
            message: "CoreText failed to register '\(fileURL.lastPathComponent)'.",
            hint: "Confirm the font file is readable and valid."
        )
        throw FyreFontRegistrationError.registrationFailed("Unknown CoreText registration error")
    }

    private static func allNamesResolvableInCoreText(of font: FyreRegisteredFont) -> Bool {
        guard !font.postScriptNames.isEmpty else { return false }
        for name in font.postScriptNames {
            let descriptor = CTFontDescriptorCreateWithNameAndSize((font.mark + name) as CFString, 0)
            guard CTFontDescriptorCreateMatchingFontDescriptor(descriptor, nil) != nil else {
                return false
            }
        }
        return true
    }

    private func record(_ file: File) {
        state.withLock { state in
            state.files.append(file)
            guard file.origin == nil else { return }
            state.registeredFamilyNames.formUnion(file.font.familyNames)
            state.registeredPostScriptNames.formUnion(file.font.postScriptNames)
        }
    }

    /// Without `families`, all texts look again.
    func notifyFamiliesChanged(_ families: Set<String>?) {
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                self.observerBox.bump(families: families)
            }
        } else {
            let box = self.observerBox
            Task { @MainActor in
                box.bump(families: families)
            }
        }
    }

    private func reportFailure(code: FyreDiagnosticCode, message: String, hint: String, address: URL? = nil) {
        Task { @MainActor in
            FyreDiagnostics.emit(
                code: code,
                message: message,
                hint: hint,
                address: address
            )
        }
    }

    /// Selects the closest PostScript name when a `.ttc` collection contains multiple faces.
    static func selectBestPostScriptName(
        from registered: FyreRegisteredFont,
        weight: FyreFontWeight,
        style: FyreFontStyle
    ) -> String? {
        guard !registered.postScriptNames.isEmpty else {
            return registered.familyNames.first
        }
        if registered.postScriptNames.count == 1 {
            return registered.postScriptNames[0]
        }

        let wantItalic = style.isSlanted
        let wantBold = weight >= .semibold
        var best = registered.postScriptNames[0]
        var bestScore = Int.min

        for name in registered.postScriptNames {
            let lower = name.lowercased()
            let isItalic = lower.contains("italic") || lower.contains("oblique")
            let isBold = lower.contains("bold") || lower.contains("black") || lower.contains("heavy") || lower.contains("semibold")
            var score = 0
            if isItalic == wantItalic { score += 4 }
            if isBold == wantBold { score += 2 }
            if !wantItalic && !wantBold && (lower.contains("regular") || (!isItalic && !isBold)) {
                score += 1
            }
            if score > bestScore {
                bestScore = score
                best = name
            }
        }
        return best
    }

    /// CSS Fonts Level 4 font-matching algorithm across registered aliases for a family.
    static func matchCSSAlias(
        in aliases: [AliasEntry],
        targetWeight: FyreFontWeight,
        targetItalic: Bool
    ) -> AliasEntry {
        // 1. Style preference: exact slant match first, otherwise fall back to all aliases.
        let styleMatches = aliases.filter { $0.style.isSlanted == targetItalic }
        let pool = styleMatches.isEmpty ? aliases : styleMatches

        // 2. Exact weight match.
        if let exact = pool.first(where: { $0.weight == targetWeight }) {
            return exact
        }

        let target = targetWeight.rawValue

        // 3. CSS Fonts Level 4 weight fallback rules:
        //    - 400..500: search ascending up to 500, then descending < target, then ascending > 500
        //    - < 400: search descending first, then ascending
        //    - > 500: search ascending first, then descending
        if target >= 400 && target <= 500 {
            if let mid = pool.filter({ $0.weight.rawValue > target && $0.weight.rawValue <= 500 })
                .min(by: { $0.weight.rawValue < $1.weight.rawValue }) {
                return mid
            }
            if let lighter = pool.filter({ $0.weight.rawValue < target })
                .max(by: { $0.weight.rawValue < $1.weight.rawValue }) {
                return lighter
            }
            if let heavier = pool.filter({ $0.weight.rawValue > 500 })
                .min(by: { $0.weight.rawValue < $1.weight.rawValue }) {
                return heavier
            }
        } else if target < 400 {
            if let lighter = pool.filter({ $0.weight.rawValue < target })
                .max(by: { $0.weight.rawValue < $1.weight.rawValue }) {
                return lighter
            }
            if let heavier = pool.filter({ $0.weight.rawValue > target })
                .min(by: { $0.weight.rawValue < $1.weight.rawValue }) {
                return heavier
            }
        } else {
            if let heavier = pool.filter({ $0.weight.rawValue > target })
                .min(by: { $0.weight.rawValue < $1.weight.rawValue }) {
                return heavier
            }
            if let lighter = pool.filter({ $0.weight.rawValue < target })
                .max(by: { $0.weight.rawValue < $1.weight.rawValue }) {
                return lighter
            }
        }

        return pool[0]
    }

    /// All names that Core Text finds a font by.
    private static func names(of font: CTFontDescriptor) -> [String] {
        [kCTFontNameAttribute, kCTFontFamilyNameAttribute, kCTFontDisplayNameAttribute].compactMap {
            CTFontDescriptorCopyAttribute(font, $0) as? String
        }
    }

    private static func extractMetadata(
        from descriptors: [CTFontDescriptor],
        fileURL: URL
    ) -> FyreRegisteredFont {
        var families: [String] = []
        var seenFamilies: Set<String> = []
        var postScripts: [String] = []
        var seenPostScripts: Set<String> = []

        for descriptor in descriptors {
            if let family = CTFontDescriptorCopyAttribute(descriptor, kCTFontFamilyNameAttribute) as? String,
               !family.isEmpty,
               seenFamilies.insert(family).inserted {
                families.append(family)
            }
            if let psName = CTFontDescriptorCopyAttribute(descriptor, kCTFontNameAttribute) as? String,
               !psName.isEmpty,
               seenPostScripts.insert(psName).inserted {
                postScripts.append(psName)
            }
        }

        return FyreRegisteredFont(
            familyNames: families,
            postScriptNames: postScripts,
            fileURL: fileURL
        )
    }

    static func normalizeFamily(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    static func normalizedFamilies(from registered: FyreRegisteredFont) -> Set<String> {
        var result: Set<String> = []
        for name in registered.familyNames {
            let normalized = normalizeFamily(name)
            if !normalized.isEmpty { result.insert(normalized) }
        }
        for name in registered.postScriptNames {
            let normalized = normalizeFamily(name)
            if !normalized.isEmpty { result.insert(normalized) }
        }
        return result
    }

    /// The ending for the file of a font. Its address and its server can be wrong, so only its first bytes count.
    private static func fileExtension(of font: Data) -> String {
        switch font.prefix(4) {
        case Data("OTTO".utf8): "otf"
        case Data("ttcf".utf8): "ttc"
        default: "ttf"
        }
    }

    private static func sha256Hex(_ data: Data) -> String {
        let digest = SHA256.hash(data: data)
        var bytes: [UInt8] = []
        bytes.reserveCapacity(64)
        for byte in digest {
            bytes.append(hexDigits[Int(byte >> 4)])
            bytes.append(hexDigits[Int(byte & 0x0f)])
        }
        return String(decoding: bytes, as: UTF8.self)
    }
}
