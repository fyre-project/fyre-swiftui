import Foundation
import os

/// How serious a problem is.
public enum FyreDiagnosticSeverity: String, Sendable, Comparable, CaseIterable {
    case info
    case warning
    case error

    private var rank: Int {
        switch self {
        case .info: return 0
        case .warning: return 1
        case .error: return 2
        }
    }

    public static func < (lhs: FyreDiagnosticSeverity, rhs: FyreDiagnosticSeverity) -> Bool {
        lhs.rank < rhs.rank
    }
}

/// What a problem is about.
public enum FyreDiagnosticCategory: String, Sendable, CaseIterable {
    case view
    case tag
    case modifier
    case attribute
    case navigation
    case environment
    case platform
    case bridge
    case capability
    case event
    case console
    case network
    case media
    case form
    case general
}

/// A problem that Fyre reports. It decides how serious that is and what it is about, as in every client
/// (client-spec 11.1).
enum FyreDiagnosticCode: String, Sendable, CaseIterable {
    case tag001 = "FYRE-TAG-001"
    case tag002 = "FYRE-TAG-002"
    case tag003 = "FYRE-TAG-003"
    case tag004 = "FYRE-TAG-004"
    case mod001 = "FYRE-MOD-001"
    case mod002 = "FYRE-MOD-002"
    case mod003 = "FYRE-MOD-003"
    case mod004 = "FYRE-MOD-004"
    case attr001 = "FYRE-ATTR-001"
    case view001 = "FYRE-VIEW-001"
    case view002 = "FYRE-VIEW-002"
    case view003 = "FYRE-VIEW-003"
    case evt001 = "FYRE-EVT-001"
    case evt002 = "FYRE-EVT-002"
    case bridge001 = "FYRE-BRIDGE-001"
    case env001 = "FYRE-ENV-001"
    case nav001 = "FYRE-NAV-001"
    case nav002 = "FYRE-NAV-002"
    case nav003 = "FYRE-NAV-003"
    case nav004 = "FYRE-NAV-004"
    case call001 = "FYRE-CALL-001"
    case reg001 = "FYRE-REG-001"
    case lifecycle001 = "FYRE-LIFECYCLE-001"
    case font001 = "FYRE-FONT-001"
    case font002 = "FYRE-FONT-002"
    case form001 = "FYRE-FORM-001"
    case console001 = "FYRE-CONSOLE-001"
    case devtools001 = "FYRE-DEVTOOLS-001"

    /// A few problems are not always equally serious. The most serious severity comes last.
    var row: (severities: [FyreDiagnosticSeverity], category: FyreDiagnosticCategory) {
        switch self {
        case .tag001, .tag002, .tag003: ([.warning], .tag)
        case .tag004: ([.error], .tag)
        case .mod001, .mod002, .mod003, .mod004: ([.warning], .modifier)
        case .attr001: ([.warning], .attribute)
        case .view001, .view003: ([.error], .view)
        case .view002: ([.warning], .view)
        case .evt001: ([.warning], .event)
        case .evt002: ([.info, .warning], .event)
        case .bridge001: ([.error], .bridge)
        case .env001: ([.warning], .environment)
        case .nav001, .nav002, .nav004: ([.warning], .navigation)
        case .nav003: ([.warning, .error], .navigation)
        case .call001: ([.warning], .capability)
        case .reg001: ([.error], .general)
        case .lifecycle001, .devtools001: ([.warning], .general)
        case .font001, .font002: ([.warning], .media)
        case .form001: ([.error], .form)
        case .console001: ([.info, .warning, .error], .console)
        }
    }

    /// `wanted` only counts if the code leaves a choice.
    func severity(_ wanted: FyreDiagnosticSeverity?) -> FyreDiagnosticSeverity {
        let severities = row.severities
        return wanted.flatMap { severities.contains($0) ? $0 : nil } ?? severities[severities.count - 1]
    }
}

/// A problem that Fyre has found, such as a wrong name in a page: what is wrong, where, and what to do.
public struct FyreDiagnosticEvent: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let timestamp: Date
    public let severity: FyreDiagnosticSeverity
    public let category: FyreDiagnosticCategory
    public let code: String
    public let nodeSummary: String?
    public let message: String
    public let hint: String?

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        severity: FyreDiagnosticSeverity,
        category: FyreDiagnosticCategory,
        code: String,
        nodeSummary: String? = nil,
        message: String,
        hint: String? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.severity = severity
        self.category = category
        self.code = code
        self.nodeSummary = nodeSummary
        self.message = message
        self.hint = hint
    }

    /// The message, after the node that it is about.
    var messageWithNode: String {
        nodeSummary.map { "\($0): \(message)" } ?? message
    }

    /// Single-line summary with the code, suitable for compact banners and pills.
    public var compactDescription: String {
        "[\(code)] \(messageWithNode)"
    }

    /// Multi-line developer-friendly console message including the fix hint.
    var formattedConsoleLine: String {
        "\(label) \(text)"
    }

    /// The start of the console line. It never holds anything from a page.
    var label: String {
        "[Fyre \(severity.rawValue.uppercased())][\(code)][\(category.rawValue)]"
    }

    /// The rest of the console line, which can quote a page, a script or an address.
    var text: String {
        guard let hint, !hint.isEmpty else { return messageWithNode }
        return "\(messageWithNode)\n  Hint: \(hint)"
    }
}

/// Says what is wrong in a page.
///
/// A mistake in a page never ends the app. Fyre leaves out what it cannot show, and reports it here. The console of Xcode shows it, too.
@MainActor
public enum FyreDiagnostics {
    private static let maxDedupeKeys = 1024

    private nonisolated static let stderrQueue = DispatchQueue(
        label: "dev.fyre.swiftui.diagnostics.stderr",
        qos: .utility
    )

    /// Minimum severity emitted to logs and `stderr`.
    #if DEBUG
    public static var minimumSeverity: FyreDiagnosticSeverity = .warning
    #else
    public static var minimumSeverity: FyreDiagnosticSeverity = .error
    #endif

    /// Whether formatted diagnostics are mirrored directly to `stderr` so developers
    /// running via `swift run` or terminal shells immediately see actionable errors
    /// without opening Console.app. Defaults to `true` in `DEBUG` builds.
    #if DEBUG
    public static var mirrorToStderr: Bool = true
    #else
    public static var mirrorToStderr: Bool = false
    #endif

    /// Optional observer callback invoked for every emitted event (used by host apps,
    /// DevTools console forwarding, and automated tests).
    public static var onEvent: (@MainActor (FyreDiagnosticEvent) -> Void)?
    /// The page whose changes are taken over at the moment. A node knows no page, so what is wrong with it goes to this one.
    private(set) static var pageBeingRead: FyreTabSession?

    /// Runs `body`, which takes over changes of this page. A task that starts in it does not keep the page.
    static func whileReading<Result>(_ page: FyreTabSession, _ body: () -> Result) -> Result {
        let before = pageBeingRead
        pageBeingRead = page
        defer { pageBeingRead = before }
        return body()
    }

    private static var observers: [UUID: @MainActor (FyreDiagnosticEvent) -> Void] = [:]
    private static var seenDedupeKeys: Set<String> = []
    private static var dedupeRing: [String] = []
    private static var dedupeCursor: Int = 0
    private static var loggers: [FyreDiagnosticCategory: Logger] = [:]

    /// Registers an additional observer invoked for every emitted event alongside ``onEvent``.
    /// Returns a token suitable for ``removeObserver(_:)``.
    @discardableResult
    public static func addObserver(
        _ observer: @escaping @MainActor (FyreDiagnosticEvent) -> Void
    ) -> UUID {
        let token = UUID()
        observers[token] = observer
        return token
    }

    /// Unregisters a previously added observer token.
    public static func removeObserver(_ token: UUID) {
        observers.removeValue(forKey: token)
    }

    private static func notifyObservers(_ event: FyreDiagnosticEvent) {
        onEvent?(event)
        let tokens = Array(observers.keys)
        for token in tokens {
            guard let observer = observers[token] else { continue }
            observer(event)
        }
    }

    /// Clears the deduplication ring (useful between test runs or hot reloads).
    package static func resetDeduplication() {
        seenDedupeKeys.removeAll(keepingCapacity: false)
        dedupeRing.removeAll(keepingCapacity: false)
        dedupeCursor = 0
    }

    /// Formats a concise node identifier such as `<Button#42 id="btn-save">`.
    static func describe(_ node: FyreNode) -> String {
        switch node.kind {
        case .element:
            if let elementID = node.explicitID, !elementID.isEmpty {
                return "<\(node.tagName)#\(node.id) id=\"\(elementID)\">"
            }
            return "<\(node.tagName)#\(node.id)>"
        case .text:
            return "#text(\(node.id))"
        case .template:
            return "<template#\(node.id)>"
        default:
            return "\(node.kind)#\(node.id)"
        }
    }

    /// Emits a structured runtime diagnostic to `os.Logger`, `stderr` (when enabled),
    /// ``onEvent``, and optionally schedules it onto `session.debugDiagnostics`.
    ///
    /// `code` decides the severity and the category. Pass `severity` only for a code that is not always equally serious.
    ///
    /// Pass `dedupeKey` when emitting from SwiftUI `View.body` or attribute getters so
    /// repeated re-renders of the same malformed node emit once rather than flooding logs.
    ///
    /// Nobody sees a password that is in an address in `message` or `hint` (client-spec 5.3). The system log keeps both private. It shows the scheme and host of `address`,
    /// the one that the diagnostic is about.
    static func emit(
        code: FyreDiagnosticCode,
        severity: FyreDiagnosticSeverity? = nil,
        message: @autoclosure () -> String,
        hint: String? = nil,
        address: URL? = nil,
        node: FyreNode? = nil,
        session: FyreTabSession? = nil,
        dedupeKey: String? = nil,
        deferSessionRecord: Bool = false
    ) {
        let severity = code.severity(severity)
        let category = code.row.category
        guard severity >= minimumSeverity else { return }
        // Without a session, it is about the page whose elements are read at the moment.
        let session = (session ?? pageBeingRead).map { $0.tabShowingScreen ?? $0 }

        if let dedupeKey {
            let scopedKey = session.map { "tab:\($0.id):\(dedupeKey)" } ?? dedupeKey
            guard recordDedupeKey(scopedKey) else { return }
        }

        // What a script writes to the console is its own affair.
        let message = category == .console ? message() : message().withoutCredentials, hint = hint?.withoutCredentials
        let event = FyreDiagnosticEvent(
            severity: severity,
            category: category,
            code: code.rawValue,
            nodeSummary: node.map { shortened(describe($0)) },
            // The stack trace of a script is of use only as a whole.
            message: category == .console ? message : shortened(message),
            hint: hint.map(shortened)
        )

        let logger = logger(for: category)
        let label = address.map { "\(event.label) \($0.schemeAndHost)" } ?? event.label
        switch severity {
        case .info:
            logger.info("\(label, privacy: .public) \(event.text, privacy: .private)")
        case .warning:
            logger.warning("\(label, privacy: .public) \(event.text, privacy: .private)")
        case .error:
            logger.error("\(label, privacy: .public) \(event.text, privacy: .private)")
        }

        if mirrorToStderr {
            if let data = (event.formattedConsoleLine + "\n").data(using: .utf8) {
                stderrQueue.async {
                    try? FileHandle.standardError.write(contentsOf: data)
                }
            }
        }

        if deferSessionRecord {
            if onEvent != nil || !observers.isEmpty {
                Task { @MainActor in
                    notifyObservers(event)
                }
            }
        } else {
            notifyObservers(event)
        }

        if let session {
            if deferSessionRecord {
                session.scheduleDiagnostic(
                    event.messageWithNode,
                    category: category.rawValue,
                    severity: severity,
                    code: code.rawValue,
                    hint: hint,
                    logToOSLog: false
                )
            } else {
                session.recordDiagnostic(
                    event.messageWithNode,
                    category: category.rawValue,
                    severity: severity,
                    code: code.rawValue,
                    hint: hint,
                    logToOSLog: false
                )
            }
        }
    }

    /// Emits diagnostics for every unresolved or misparsed modifier in `parsed` on `node`.
    static func reportModifierIssues(
        _ parsed: ParsedModifierCollection,
        style: String,
        on node: FyreNode,
        session: FyreTabSession?
    ) {
        guard parsed.hasIssues else { return }
        reportModifierIssues(parsed.issues, on: node, session: session)
    }

    static func reportModifierIssues(_ issues: [ModifierResolutionIssue], on node: FyreNode, session: FyreTabSession?) {
        guard minimumSeverity <= .warning else { return }
        for issue in issues {
            let dedupeKey = "mod:\(node.id):\(issue.code):\(issue.name):\(issue.rawSyntax)"
            emit(
                code: FyreDiagnosticCode(rawValue: issue.code) ?? .mod002,
                message: issue.message,
                hint: issue.hint,
                node: node,
                session: session,
                dedupeKey: dedupeKey,
                deferSessionRecord: true
            )
        }
    }

    /// Leaves out the middle of a long text. It can quote an attribute that holds a whole font or image.
    private static func shortened(_ text: String) -> String {
        guard text.utf8.count > 1_000, text.count > 1_000 else { return text }
        return "\(text.prefix(500))…\(text.suffix(500))"
    }

    private static func recordDedupeKey(_ key: String) -> Bool {
        guard seenDedupeKeys.insert(key).inserted else {
            return false
        }
        if dedupeRing.count < maxDedupeKeys {
            dedupeRing.append(key)
        } else {
            let evicted = dedupeRing[dedupeCursor]
            seenDedupeKeys.remove(evicted)
            dedupeRing[dedupeCursor] = key
            dedupeCursor = (dedupeCursor + 1) % maxDedupeKeys
        }
        return true
    }

    private static func logger(for category: FyreDiagnosticCategory) -> Logger {
        if let existing = loggers[category] {
            return existing
        }
        let created: Logger
        switch category {
        case .console:
            created = FyreLoggers.console
        case .network:
            created = FyreLoggers.network
        case .modifier:
            created = FyreLoggers.modifiers
        case .navigation:
            created = FyreLoggers.navigation
        case .media:
            created = FyreLoggers.media
        case .view, .tag, .attribute:
            created = FyreLoggers.dom
        default:
            created = Logger(subsystem: FyreLoggers.subsystem, category: category.rawValue)
        }
        loggers[category] = created
        return created
    }
}
