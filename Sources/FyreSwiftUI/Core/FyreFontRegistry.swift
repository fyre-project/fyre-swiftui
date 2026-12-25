import CoreText
import CryptoKit
import Foundation
import Observation
import os
import Synchronization
import FyreBridge

/// Errors raised when fetching or registering custom fonts with CoreText via ``FyreFontRegistry``.
enum FyreFontRegistrationError: Error, LocalizedError, Sendable, Equatable {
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

    var errorDescription: String? {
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
struct FyreRegisteredFont: Sendable, Equatable {
    /// One of the fonts in the file. A variable font has one for each weight with a name, such as "Bold".
    struct Member: Sendable, Equatable {
        var postScriptName: String
        /// How bold, wide and slanted it is for Core Text, from -1 to 1.
        let weight: Double
        let width: Double
        let slant: Double
        /// How many axes of a variable font are not at their normal place. The numbers above do not say it for each axis.
        let variations: Int
    }

    var familyNames: [String]
    var members: [Member]
    let fileURL: URL

    /// What Core Text has in front of these names. It is empty for a font of the app.
    var mark = ""
    /// Whether one of the fonts has more than one weight, or something else that can vary.
    let isVariable: Bool

    var postScriptNames: [String] { members.map(\.postScriptName) }

    /// The one that fits best, in the order of CSS Fonts 4 (section 5.2). A page cannot name a width, so it means the normal one.
    func member(for face: FyreFontFace) -> Member? {
        func distances(_ member: Member) -> [Double] {
            [abs(member.width), (abs(member.slant) > 0.01) == face.style.isSlanted ? 0 : 1,
             abs(member.weight - face.weightInCoreText), Double(member.variations)]
        }
        return members.min { distances($0).lexicographicallyPrecedes(distances($1)) }
    }
}

private extension FyreRegisteredFont {
    /// The font with the names that it had before `FyreFontNames` has added the mark.
    func removing(_ mark: String) -> FyreRegisteredFont {
        var font = self
        font.mark = mark
        font.familyNames = familyNames.map { String($0.dropFirst(mark.count)) }
        for index in members.indices { font.members[index].postScriptName.removeFirst(mark.count) }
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
    private weak let registry: FyreFontRegistry?

    fileprivate init(_ file: FyreFontRegistry.File, in registry: FyreFontRegistry) {
        font = file.font
        content = file.content
        names = FyreFontRegistry.normalizedFamilies(from: file.font)
        origin = file.origin
        self.registry = registry
    }

    deinit {
        registry?.endUse(of: font)
    }
}

/// Loading lifecycle state for a declared remote font family.
enum FyreFontLoadState: Sendable, Equatable {
    case idle
    case loading(display: FyreFontDisplay)
    case loaded
    case failed(String)
}

/// Resolution result mapping a CSS/VML custom font request to a CoreText font name.
struct FyreResolvedCustomFont: Sendable, Equatable {
    /// PostScript or family name to pass to `SwiftUI.Font.custom(_:...)`.
    let coreTextName: String
    /// Whether an explicit CSS `@font-face` / `<FontFace>` alias matched.
    let matchedAlias: Bool
    /// Whether the matched alias already encodes the requested weight (avoiding synthetic re-bolding).
    let matchedWeight: Bool
    /// Whether the matched alias already encodes the requested slanted style.
    let matchedItalic: Bool
}

extension FyreResolvedCustomFont {
    /// A font that no rule has named, such as one of the system.
    init(name: String) {
        self.init(coreTextName: name, matchedAlias: false, matchedWeight: false, matchedItalic: false)
    }
}

/// Limits for remote web fonts.
struct FyreFontRegistryConfiguration: Sendable, Equatable {
    var maxDownloadBytes: Int
    var blockDisplayTimeout: Duration

    init(maxDownloadBytes: Int = FyreFontRegistry.maxFontBytes, blockDisplayTimeout: Duration = .seconds(3)) {
        self.maxDownloadBytes = max(1, maxDownloadBytes)
        self.blockDisplayTimeout = max(.zero, blockDisplayTimeout)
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
final class FyreFontRegistry: Sendable {
    static let maxFontBytes = 16 * 1024 * 1024

    /// A font that a name stands for.
    struct AliasEntry: Sendable, Equatable {
        let face: FyreFontFace
        /// The name in Core Text.
        let postScriptName: String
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

        /// Whether the next page can have the file, too, before its server has answered.
        func isKept(from download: FyreDownload) -> Bool {
            addresses.contains { $0.download == download && $0.version?.mayBeKept != false }
        }
    }

    private struct InFlightLoad: Sendable {
        let id: UUID
        let task: Task<FyreFontFile, any Error>
        var activeWaiters: Int
    }

    /// A font as the app has registered it.
    private struct AppFont: Sendable, Equatable {
        let entry: AliasEntry
        let font: FyreRegisteredFont
        /// Whether the file says the same about the weight and the slant.
        let isAsInFile: Bool
    }

    /// The fonts of the app that have one name.
    private struct AppFamily: Sendable {
        var fonts: [AppFont] = []
        /// What a text gets. There is nothing until the first names are ready.
        var faces: [AliasEntry] = []
        /// Files with a common mark. There are none as long as the texts use the names in the files.
        var files: [FyreFontFile] = []
        /// Whether a text has asked for it, so that SwiftUI can know its names.
        var isInUse = false
        /// Whether the app has other fonts by now.
        var isOutdated = false

        /// Whether SwiftUI finds the bold and the italic font by the names in the files.
        var canUseNamesInFiles: Bool {
            !isInUse && (fonts.count == 1 || fonts.allSatisfy(\.isAsInFile) && Set(fonts.flatMap(\.font.familyNames)).count == 1)
        }
    }

    /// The fonts of a family of the app that are on their way with `display: block`.
    private struct ActiveBlockLoad: Sendable {
        var faces: [FyreFontFace]
        /// The end of the time of the first one. No text waits for longer, also if another one has begun later.
        let deadline: ContinuousClock.Instant
        var timeoutTask: Task<Void, Never>?
    }

    private struct State: Sendable {
        /// In the order in which they have come.
        var files: [File] = []
        var inFlight: [FyreDownload: InFlightLoad] = [:]

        // The names of the app's own fonts. A page keeps those of its fonts itself.
        var registeredFamilyNames: Set<String> = []
        var aliases: [String: AppFamily] = [:]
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

    init(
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
    var revision: UInt64 {
        observerBox.getOrCreate().globalRevision
    }

    /// Per-family revision read by `FontModifier` / `TextView` so registering a remote font
    /// invalidates ONLY SwiftUI views referencing that CSS family.
    @MainActor
    func revision(for family: String) -> UInt64 {
        let normalized = Self.normalizeFamily(family)
        guard !normalized.isEmpty else { return 0 }
        return observerBox.getOrCreate().slot(for: normalized).revision
    }

    /// Current loading state for a `family` of the app.
    func loadState(for family: String) -> FyreFontLoadState {
        state.withLock { $0.loadStates[Self.normalizeFamily(family)] ?? .idle }
    }

    /// For how long a text can stay hidden while its font is on its way (`font-display: block`).
    var blockDisplayTimeout: Duration { configuration.blockDisplayTimeout }

    // MARK: - Local Registration

    /// Registers a local font file (`.ttf`, `.otf`, `.ttc`) for the current process.
    ///
    /// Repeated calls for the same standardized file URL are idempotent.
    @discardableResult
    func registerFont(at url: URL) throws -> FyreRegisteredFont {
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
    func registerFont(data: Data) throws -> FyreRegisteredFont {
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
              let font = font(in: file, mark: mark, at: fileURL) else { return nil }
        return (file, font)
    }

    /// What Core Text finds in a file that has `mark` in front of its names.
    private static func font(in file: Data, mark: String, at fileURL: URL) -> FyreRegisteredFont? {
        guard let descriptors = CTFontManagerCreateFontDescriptorsFromData(file as CFData) as? [CTFontDescriptor],
              !descriptors.isEmpty,
              // Core Text could get a name from another place in the file. Then all pages would find the font.
              descriptors.allSatisfy({ names(of: $0).allSatisfy { $0.hasPrefix(mark) } })
        else {
            return nil
        }
        return extractMetadata(from: descriptors, fileURL: fileURL).removing(mark)
    }

    /// Letters that nobody can guess. All marks are 14 letters long.
    static func newMark() -> String {
        "F" + String(UInt64.random(in: .max / 2 ... .max), radix: 36)
    }

    // MARK: - Fonts That Belong Together

    /// A font of a family. Core Text gets a copy of it, so that all of them have one mark.
    struct Relative: Sendable {
        let file: FyreFontFile
        /// The weight and the slant of the copy, which also gets a new name. Without this, all that stays as in the file.
        var face: FyreFontFace?
        /// While the font is on its way: the name in Core Text of the one in `file` that a text would show otherwise. The copy
        /// takes the space of that one, but shows nothing.
        var model: String?

        /// Says which copy it is, as the content of a file does.
        var content: URL {
            guard let face else { return file.content }
            return file.content.appendingPathExtension(model == nil ? face.label : "\(face.label)-invisible")
        }

        /// What a text gets that waits for this font, unless the system has not taken the copy.
        func entryOfInvisibleFont(among copies: [FyreFontFile]) -> AliasEntry? {
            guard model != nil, let face, let copy = copies.first(where: { $0.content == content }) else { return nil }
            return FyreFontRegistry.entry(for: face, in: copy.font)
        }
    }

    /// The family of the `fonts` with one name. Core Text can also find a bold or an italic one among the `others`.
    ///
    /// As in a browser, only the page says how bold each font of a name is. But if each file has a name of its own, the files
    /// say it, as in SwiftUI. A file with several fonts or weights always does.
    ///
    /// For each font that a text has to wait for, there is an invisible one. So SwiftUI itself decides which text waits, also
    /// inside a bold stack.
    static func relatives(
        of fonts: [(entry: AliasEntry, file: FyreFontFile?)], others: [FyreFontFile] = [], waiting: [FyreFontFace]
    ) -> [Relative] {
        let isOnlyFont = fonts.count == 1 && waiting.isEmpty
        var relatives: [Relative] = []
        func add(_ file: FyreFontFile, as face: FyreFontFace?) {
            let names = file.font.postScriptNames
            if let face, names.count == 1, !file.font.isVariable {
                relatives.append(Relative(file: file, face: face))
            } else if relatives.allSatisfy({ Set(names).isDisjoint(with: $0.file.font.postScriptNames) }) {
                // Of two files with the same names, Core Text would only take one.
                relatives.append(Relative(file: file))
            }
        }
        for font in fonts {
            if let file = font.file { add(file, as: isOnlyFont ? nil : font.entry.face) }
        }
        for file in others { add(file, as: nil) }

        var faces = fonts.map(\.entry.face)
        for face in waiting where !fonts.isEmpty && !faces.contains(face) {
            faces.append(face)
            let other = matchCSSFace(in: fonts.map(\.entry.face), weight: face.weight, isItalic: face.style.isSlanted)
            if let font = fonts.first(where: { $0.entry.face == other }), let file = font.file {
                relatives.append(Relative(file: file, face: face, model: font.entry.postScriptName))
            }
        }
        return relatives
    }

    /// What a text gets for a font: the copy as the page or as the file says, or else the file alone. In a file with several
    /// fonts, it can be the one with this `name`.
    static func entry(
        for face: FyreFontFace, in file: FyreFontFile, among copies: [FyreFontFile], named name: String? = nil
    ) -> AliasEntry? {
        let contents = [Relative(file: file, face: face).content, file.content]
        let copy = contents.compactMap { content in copies.first { $0.content == content } }.first
        return entry(for: face, in: (copy ?? file).font, named: name)
    }

    private static func entry(for face: FyreFontFace, in font: FyreRegisteredFont, named name: String? = nil) -> AliasEntry? {
        if let own = font.postScriptNames.first(where: { normalizeFamily($0) == name }) {
            return AliasEntry(face: face, postScriptName: font.mark + own)
        }
        guard let member = font.member(for: face) else { return nil }
        let best = font.mark + member.postScriptName
        // A variable font also has the weights between those with a name.
        let isExact = !font.isVariable || abs(member.weight - face.weightInCoreText) < 0.01
        return AliasEntry(face: face, postScriptName: isExact ? best : self.name(of: best, with: face.weight) ?? best)
    }

    /// The name that Core Text has for a variable font with exactly this weight. `nil` if the weight cannot vary.
    private static func name(of font: String, with weight: FyreFontWeight) -> String? {
        let axis = 0x7767_6874 // "wght"
        let font = CTFontCreateWithName(font as CFString, 0, nil)
        let axes = CTFontCopyVariationAxes(font) as? [[String: Any]] ?? []
        guard let weights = axes.first(where: { $0[kCTFontVariationAxisIdentifierKey as String] as? Int == axis }),
              // Old fonts of Apple have another scale, where 1 is the normal weight.
              let lowest = weights[kCTFontVariationAxisMinimumValueKey as String] as? Double, lowest >= 1,
              let highest = weights[kCTFontVariationAxisMaximumValueKey as String] as? Double else { return nil }
        var variation = CTFontCopyVariation(font) as? [Int: Double] ?? [:]
        variation[axis] = min(max(Double(weight.rawValue), lowest), highest)
        let attributes = CTFontDescriptorCreateWithAttributes([kCTFontVariationAttribute: variation] as CFDictionary)
        let name = CTFontCopyPostScriptName(CTFontCreateCopyWithAttributes(font, 0, nil, attributes))
        let isKnown = CTFontCopyPostScriptName(CTFontCreateWithName(name, 0, nil)) as String == name as String
        return isKnown ? name as String : nil
    }

    /// Registers fonts once more, as one family with a new mark. Only then Core Text finds the bold one when a stack around a
    /// text is bold.
    ///
    /// No other file gets this mark later. SwiftUI never looks again for a name that it knows, so nobody would notice it.
    /// An invisible font that this system does not take is not among them.
    func registerFamily(_ relatives: [Relative]) async throws -> [FyreFontFile] {
        try registration.withLock { _ in try makeFamily(relatives) }
    }

    /// Needs the lock for `registration`.
    private func makeFamily(_ relatives: [Relative]) throws -> [FyreFontFile] {
        if let family = family(relatives.map(\.content)) { return family }
        let mark = Self.newMark()
        // A file that keeps its names also keeps its family. The others join it.
        let familyName = relatives.first { $0.face == nil }?.file.font.familyNames.first ?? ""
        return try relatives.enumerated().compactMap { index, relative -> FyreFontFile? in
            let name = "\(mark)-\(relative.face?.label ?? "\(index)")"
            if relative.model != nil { return try? register(relative, named: name, in: familyName, mark: mark) }
            return try register(relative, named: name, in: familyName, mark: mark)
        }
    }

    private func register(_ relative: Relative, named name: String, in family: String, mark: String) throws -> FyreFontFile {
        guard let copy = try Self.copy(of: relative, named: name, in: family, mark: mark) else {
            throw FyreFontRegistrationError.invalidFontData
        }
        let fileURL = tempDirectory.appendingPathComponent("\(name).\(Self.fileExtension(of: copy))", isDirectory: false)
        guard let font = Self.font(in: copy, mark: mark, at: fileURL) else { throw FyreFontRegistrationError.invalidFontData }
        return try register(copy, as: font, content: relative.content, origin: relative.file.origin)
    }

    /// The file of a copy, or `nil` if the font is an unusual one.
    private static func copy(of relative: Relative, named name: String, in family: String, mark: String) throws -> Data? {
        if let model = relative.model, let face = relative.face {
            let font = CTFontCreateWithName(model as CFString, 0, nil)
            guard CTFontCopyPostScriptName(font) as String == model else { return nil }
            return FyreInvisibleFont.file(like: font, named: name, in: mark + family, as: face)
        }
        let font = relative.file.font
        let file = try Data(contentsOf: font.fileURL)
        if let face = relative.face, let copy = FyreFontNames.renaming(file, to: name, in: mark + family, as: face) { return copy }
        let copy = font.mark.isEmpty
            ? FyreFontNames.adding(mark, to: file) : FyreFontNames.replacing(font.mark, with: mark, in: file)
        return font.familyNames.contains(family) ? copy : copy.flatMap { FyreFontNames.moving($0, to: mark + family) }
    }

    /// The files with these contents and a mark that they share, if Core Text has them like that, and no other file with it.
    func family(_ contents: [URL]) -> [FyreFontFile]? {
        let family = state.withLock { state -> [File]? in
            for mark in state.files.filter({ $0.content == contents.first && !$0.font.mark.isEmpty }).map(\.font.mark) {
                let places = contents.compactMap { content in
                    state.files.firstIndex { $0.font.mark == mark && $0.content == content }
                }
                guard places.count == contents.count,
                      places.count == state.files.filter({ $0.font.mark == mark }).count else { continue }
                for place in places { state.files[place].uses += 1 }
                return places.map { state.files[$0] }
            }
            return nil
        }
        return family?.map { FyreFontFile($0, in: self) }
    }

    // MARK: - Letting Go of a Font

    /// The next page of a site often has the same fonts, so a file stays for another second. The files of a family go together,
    /// so that nobody gets only some of them.
    fileprivate func endUse(of font: FyreRegisteredFont) {
        let isUnused = state.withLock { state in
            guard let index = state.files.firstIndex(where: { $0.font.fileURL == font.fileURL }) else { return false }
            state.files[index].uses -= 1
            return state.files[index].uses == 0 && !font.mark.isEmpty
        }
        guard isUnused else { return }
        Task.detached { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            self?.unregisterFiles { $0.font.mark == font.mark && $0.uses == 0 }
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
    ///
    /// With `display: .block`, a text shows nothing until its own font has come, or until the time of the first font of the
    /// family is over.
    @discardableResult
    func loadFont(_ descriptor: FyreFontFaceDescriptor) async throws -> FyreRegisteredFont {
        let url = try address(of: descriptor)
        if let font = try localFile(at: url, of: descriptor.family, for: nil, since: nil)?.font {
            bindAlias(for: descriptor, registered: font)
            return font
        }

        let family = Self.normalizeFamily(descriptor.family)
        let startedBlockDisplay = beginLoadingState(for: family, descriptor)
        if startedBlockDisplay {
            notifyFamiliesChanged([family])
        }
        do {
            let font = try await download(url, for: nil, since: nil).font
            bindAlias(for: descriptor, registered: font)
            endLoadingState(for: family, descriptor)
            return font
        } catch {
            let failedState: FyreFontLoadState = (error is CancellationError)
                ? .idle
                : .failed(error.localizedDescription)
            endLoadingState(for: family, descriptor, outcome: failedState)
            notifyFamiliesChanged([family])
            throw error
        }
    }

    /// The file from an address, or the one that is at ``temporaryURL(of:for:)``, if a page of the same origin has it already.
    ///
    /// `isNew` says whether its server has answered since `start`, when the page has begun. One that nobody may keep has to be
    /// new.
    func fileInUse(
        at url: URL?, on page: URL, since start: ContinuousClock.Instant
    ) -> (file: FyreFontFile, isNew: Bool)? {
        guard let url else { return nil }
        let download = FyreDownload(url, for: page)
        func isNew(_ file: File) -> Bool { file.font.fileURL == url || file.isFrom(download, since: start) }
        let file = state.withLock { state in state.useFile { isNew($0) || $0.isKept(from: download) } }
        return file.map { (FyreFontFile($0, in: self), isNew($0)) }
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
    func bindAlias(for descriptor: FyreFontFaceDescriptor, registered: FyreRegisteredFont) {
        let family = Self.normalizeFamily(descriptor.family)
        let face = descriptor.face
        guard !family.isEmpty, let entry = Self.entry(for: face, in: registered) else { return }
        let traits = CTFontGetSymbolicTraits(CTFontCreateWithName(entry.postScriptName as CFString, 0, nil))
        let isAsInFile = traits.contains(.traitBold) == (face.weight >= .semibold)
            && traits.contains(.traitItalic) == face.style.isSlanted
        let font = AppFont(entry: entry, font: registered, isAsInFile: isAsInFile)
        state.withLock { state in
            state.registeredFamilyNames.insert(descriptor.family)
            var known = state.aliases[family] ?? AppFamily()
            guard !known.fonts.contains(font) else { return }
            known.fonts.removeAll { $0.entry.face == face }
            known.fonts.append(font)
            known.isOutdated = true
            state.aliases[family] = known
        }
        updateFamily(family)
        notifyFamiliesChanged(Self.normalizedFamilies(from: registered).union([family]))
    }

    /// Gives a family of the app names for everything that it has now.
    ///
    /// SwiftUI never looks again for a name that it knows, so a bold text would keep the regular font for good. That is why a
    /// family that a text has asked for gets new names together with another font.
    private func updateFamily(_ name: String) {
        // Two fonts of a family can come at the same time.
        registration.withLock { _ in
            var waiting: [FyreFontFace] = []
            let family = state.withLock { state -> AppFamily? in
                guard let family = state.aliases[name] else { return nil }
                if let load = state.activeBlockLoads[name], ContinuousClock.now < load.deadline {
                    waiting = load.faces.filter { face in !family.fonts.contains { $0.entry.face == face } }
                }
                state.aliases[name]?.isOutdated = false
                if waiting.isEmpty, family.files.isEmpty, family.canUseNamesInFiles || !family.isOutdated {
                    state.aliases[name]?.faces = family.fonts.map(\.entry)
                    state.loadStates[name] = .loaded
                    return nil
                }
                return family
            }
            guard let family else { return }

            let fonts = family.fonts.map { font in (entry: font.entry, file: useFile { $0.font.fileURL == font.font.fileURL }) }
            let relatives = Self.relatives(of: fonts, waiting: waiting)
            // Without a common mark, for example on a full disk, a text still gets each file alone.
            let copies = (try? makeFamily(relatives)) ?? []
            let faces = fonts.map { font in
                font.file.flatMap { Self.entry(for: font.entry.face, in: $0, among: copies) } ?? font.entry
            }
            // The old files go after the lock is free.
            _ = state.withLock { state -> [FyreFontFile]? in
                guard let old = state.aliases[name]?.files else { return nil }
                state.aliases[name]?.faces = faces + relatives.compactMap { $0.entryOfInvisibleFont(among: copies) }
                state.aliases[name]?.files = copies
                state.loadStates[name] = .loaded
                return old
            }
        }
    }

    /// Resolves a CSS/VML custom font family + weight/italic request to the best registered
    /// CoreText PostScript name following CSS Fonts Level 4 weight & style matching.
    ///
    /// It only finds the fonts of the app itself. Any other name stays as it is, and leads to a font of the system or the
    /// app, or to none.
    func resolveCustomFont(
        family: String,
        weight: FyreFontWeight = .regular,
        isItalic: Bool = false
    ) -> FyreResolvedCustomFont {
        let name = Self.normalizeFamily(family)
        let (faces, isWaiting) = state.withLock { state in
            let faces = state.aliases[name]?.faces ?? []
            if !faces.isEmpty { state.aliases[name]?.isInUse = true }
            return (faces, state.activeBlockLoads[name].map { ContinuousClock.now < $0.deadline } == true)
        }
        if let font = Self.resolvedFont(in: faces, weight: weight, isItalic: isItalic) { return font }
        let invisible = isWaiting ? FyreInvisibleFont.name(hidesRegularTexts: true, hidesBoldTexts: true) : nil
        return FyreResolvedCustomFont(name: invisible ?? family)
    }

    static func resolvedFont(in faces: [AliasEntry], weight: FyreFontWeight, isItalic: Bool) -> FyreResolvedCustomFont? {
        let face = matchCSSFace(in: faces.map(\.face), weight: weight, isItalic: isItalic)
        return faces.first { $0.face == face }.map { font in
            FyreResolvedCustomFont(
                coreTextName: font.postScriptName,
                matchedAlias: true,
                matchedWeight: font.face.weight == weight,
                matchedItalic: font.face.style.isSlanted == isItalic
            )
        }
    }

    /// Returns the family names (including CSS aliases) of the fonts that the app itself has registered.
    var registeredFamilyNames: Set<String> {
        state.withLock { $0.registeredFamilyNames }
    }

    /// Number of font files currently registered through this registry.
    var registeredFontCount: Int {
        state.withLock { $0.files.count }
    }

    /// Returns whether the app itself has registered a font with `familyName` (exact or CSS alias, case-insensitive).
    func isRegistered(familyName: String) -> Bool {
        let family = Self.normalizeFamily(familyName)
        return state.withLock { $0.registeredFamilyNames.contains(familyName) || $0.aliases[family] != nil }
    }

    /// Forgets what nobody uses at the moment.
    func clearCache() {
        (fetcher as? FyreDefaultFontFetcher)?.clearCache()
    }

    /// Unregisters all fonts that the app has registered through this instance, and cancels its downloads. The fonts of a
    /// page go with their page.
    func unregisterAll() {
        // The files of the families go after the lock is free.
        let (downloads, timers, _) = state.withLock { state in
            let timers = state.activeBlockLoads.values.compactMap(\.timeoutTask)
            let families = state.aliases
            state.registeredFamilyNames.removeAll(keepingCapacity: false)
            state.aliases.removeAll(keepingCapacity: false)
            state.loadStates.removeAll(keepingCapacity: false)
            state.activeBlockLoads.removeAll(keepingCapacity: false)
            return (state.removeDownloadsOfApp(), timers, families)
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
            let isMissing = error.isAnswer || useFile { $0.isKept(from: FyreDownload(url, for: page)) } == nil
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
                let old = state.files.first { $0.isKept(from: download) }
                state.remember(error.isAnswer ? nil : old?.font, at: download, version: old?.version(from: download))
            case .failure:
                break
            }
        }
    }

    // MARK: - Block Display Lifecycle

    private func beginLoadingState(for family: String, _ descriptor: FyreFontFaceDescriptor) -> Bool {
        guard !family.isEmpty else { return false }
        let blockTimeout = configuration.blockDisplayTimeout
        return state.withLock { state in
            let isThere = state.aliases[family] != nil
            if !isThere { state.loadStates[family] = .loading(display: descriptor.display) }
            guard descriptor.display == .block, blockTimeout > .zero else {
                return false
            }
            if state.activeBlockLoads[family] != nil {
                state.activeBlockLoads[family]?.faces.append(descriptor.face)
                return false
            }
            // A text that is on the screen does not hide again.
            guard !isThere else { return false }

            let deadline = ContinuousClock.now + blockTimeout
            let timeoutTask = Task { [weak self] in
                try? await Task.sleep(until: deadline)
                guard !Task.isCancelled, let self else { return }
                self.updateFamily(family)
                self.notifyFamiliesChanged([family])
            }
            state.activeBlockLoads[family] = ActiveBlockLoad(faces: [descriptor.face], deadline: deadline, timeoutTask: timeoutTask)
            return true
        }
    }

    /// `outcome` is for a family that got no font. Only `updateFamily` makes a family `.loaded`, together with its names.
    private func endLoadingState(
        for family: String,
        _ descriptor: FyreFontFaceDescriptor,
        outcome: FyreFontLoadState = .idle
    ) {
        guard !family.isEmpty else { return }
        let taskToCancel: Task<Void, Never>? = state.withLock { state in
            if state.aliases[family] == nil {
                state.loadStates[family] = outcome
            }
            guard descriptor.display == .block, var active = state.activeBlockLoads[family] else {
                return nil
            }
            let index = active.faces.firstIndex(of: descriptor.face)
            if let index { active.faces.remove(at: index) }
            state.activeBlockLoads[family] = active.faces.isEmpty ? nil : active
            return active.faces.isEmpty ? active.timeoutTask : nil
        }
        taskToCancel?.cancel()
        updateFamily(family)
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
            guard file.origin == nil, file.font.mark.isEmpty else { return }
            state.registeredFamilyNames.formUnion(file.font.familyNames)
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

    /// CSS Fonts Level 4 font-matching algorithm across the faces of a family.
    static func matchCSSFace(in faces: [FyreFontFace], weight targetWeight: FyreFontWeight, isItalic: Bool) -> FyreFontFace? {
        // 1. Style preference: exact slant match first, otherwise fall back to all faces.
        let styleMatches = faces.filter { $0.style.isSlanted == isItalic }
        let pool = styleMatches.isEmpty ? faces : styleMatches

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

        return pool.first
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
        var members: [FyreRegisteredFont.Member] = []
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
                let traits = CTFontDescriptorCopyAttribute(descriptor, kCTFontTraitsAttribute) as? [String: Any]
                let variation = CTFontDescriptorCopyAttribute(descriptor, kCTFontVariationAttribute) as? [Int: Double]
                func trait(_ key: CFString) -> Double { traits?[key as String] as? Double ?? 0 }
                members.append(FyreRegisteredFont.Member(
                    postScriptName: psName,
                    weight: trait(kCTFontWeightTrait),
                    width: trait(kCTFontWidthTrait),
                    slant: trait(kCTFontSlantTrait),
                    variations: variation?.count ?? 0
                ))
            }
        }

        let isVariable = descriptors.contains {
            (CTFontDescriptorCopyAttribute($0, kCTFontVariationAxesAttribute) as? [Any])?.isEmpty == false
        }
        return FyreRegisteredFont(familyNames: families, members: members, fileURL: fileURL, isVariable: isVariable)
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
