import CCraneMock
import Foundation

// MARK: - VSS 1.0 Security & Resource Limits (§2.3)

/// Resource and security bounds enforced by the VSS 1.0 Core parser and engine (§2.3).
public enum LocalVSSLimits {
    /// Maximum byte budget per stylesheet source (UTF-8 bytes).
    public static let maxStylesheetBytes: Int = 512_000
    /// Maximum nesting depth for rules, at-rules, and logical selector expressions.
    public static let maxNestingDepth: Int = 64
    /// Maximum `@import` chain depth.
    public static let maxImportDepth: Int = 8
    /// Maximum recursive substitution depth for `var()` / `attr()` fallbacks.
    public static let maxVarExpansionDepth: Int = 32
    /// Maximum expanded UTF-8 byte length for a single resolved modifier statement.
    public static let maxVarExpandedBytes: Int = 4_096
}

// MARK: - Diagnostics

/// Structured warning or informational diagnostic produced during VSS parsing or resolution (§13).
public struct VSSDiagnostic: Sendable, Equatable {
    public enum Severity: String, Sendable, Equatable {
        case info
        case warning
    }

    public let severity: Severity
    public let message: String

    public init(severity: Severity = .warning, message: String) {
        self.severity = severity
        self.message = message
    }
}

// MARK: - Specificity (§5.3)

/// CSS Selectors Level 4 specificity 3-tuple `(A, B, C)` (§5.3).
public struct VSSSpecificity: Sendable, Equatable, Hashable, Comparable {
    public let a: Int
    public let b: Int
    public let c: Int

    public static let zero = VSSSpecificity(a: 0, b: 0, c: 0)

    public init(a: Int, b: Int, c: Int) {
        self.a = a
        self.b = b
        self.c = c
    }

    public static func < (lhs: VSSSpecificity, rhs: VSSSpecificity) -> Bool {
        if lhs.a != rhs.a { return lhs.a < rhs.a }
        if lhs.b != rhs.b { return lhs.b < rhs.b }
        return lhs.c < rhs.c
    }

    public static func + (lhs: VSSSpecificity, rhs: VSSSpecificity) -> VSSSpecificity {
        VSSSpecificity(a: lhs.a + rhs.a, b: lhs.b + rhs.b, c: lhs.c + rhs.c)
    }

    static func += (lhs: inout VSSSpecificity, rhs: VSSSpecificity) {
        lhs = lhs + rhs
    }
}

// MARK: - Selector AST (§5)

public enum VSSAttributeOperator: Sendable, Equatable, Hashable {
    case exists
    case equals
    case includes
    case dashMatch
    case prefix
    case suffix
    case substring
}

public enum VSSAttributeCaseSensitivity: Sendable, Equatable, Hashable {
    case sensitive
    case insensitive
}

public struct VSSNthExpression: Sendable, Equatable, Hashable {
    public let a: Int
    public let b: Int
    public let ofSelectors: [VSSComplexSelector]?

    public init(a: Int, b: Int, ofSelectors: [VSSComplexSelector]? = nil) {
        self.a = a
        self.b = b
        self.ofSelectors = ofSelectors
    }

    public func matches(oneBasedIndex index: Int) -> Bool {
        guard index >= 1 else { return false }
        if a == 0 {
            return index == b
        }
        let (diff, overflow) = index.subtractingReportingOverflow(b)
        guard !overflow else { return false }
        if diff % a != 0 { return false }
        return (diff / a) >= 0
    }
}

public enum VSSPseudoClass: Sendable, Equatable, Hashable {
    case root
    case firstChild
    case lastChild
    case onlyChild
    case nthChild(VSSNthExpression)
    case nthLastChild(VSSNthExpression)
    case empty
    case hover
    case active
    case focus
    case focusVisible
    case focusWithin
    case disabled
    case enabled
    case checked
    case invalid
    case placeholderShown
    case isSelectors([VSSComplexSelector])
    case whereSelectors([VSSComplexSelector])
    case notSelectors([VSSComplexSelector])
    case hasSelectors([VSSRelativeSelector])
}

public enum VSSPseudoElement: Sendable, Equatable, Hashable {
    case slot(String)
}

public enum VSSSimpleSelector: Sendable, Equatable, Hashable {
    case type(String)
    case universal
    case className(String)
    case id(String)
    case attribute(
        name: String,
        op: VSSAttributeOperator,
        value: String?,
        caseSensitivity: VSSAttributeCaseSensitivity
    )
    case pseudoClass(VSSPseudoClass)
    case nestingParent
}

public struct VSSCompoundSelector: Sendable, Equatable, Hashable {
    public let simples: [VSSSimpleSelector]
    public let pseudoElement: VSSPseudoElement?

    public init(simples: [VSSSimpleSelector], pseudoElement: VSSPseudoElement? = nil) {
        self.simples = simples
        self.pseudoElement = pseudoElement
    }

    public var specificity: VSSSpecificity {
        var total = VSSSpecificity.zero
        for simple in simples {
            switch simple {
            case .id:
                total += VSSSpecificity(a: 1, b: 0, c: 0)
            case .className, .attribute:
                total += VSSSpecificity(a: 0, b: 1, c: 0)
            case .type:
                total += VSSSpecificity(a: 0, b: 0, c: 1)
            case .universal, .nestingParent:
                break
            case let .pseudoClass(pc):
                switch pc {
                case .whereSelectors:
                    break
                case let .isSelectors(list), let .notSelectors(list):
                    if let maxSpec = list.map(\.specificity).max() {
                        total += maxSpec
                    }
                case let .hasSelectors(list):
                    if let maxSpec = list.map(\.specificity).max() {
                        total += maxSpec
                    }
                case let .nthChild(expr), let .nthLastChild(expr):
                    total += VSSSpecificity(a: 0, b: 1, c: 0)
                    if let ofList = expr.ofSelectors, let maxSpec = ofList.map(\.specificity).max() {
                        total += maxSpec
                    }
                default:
                    total += VSSSpecificity(a: 0, b: 1, c: 0)
                }
            }
        }
        if pseudoElement != nil {
            total += VSSSpecificity(a: 0, b: 0, c: 1)
        }
        return total
    }
}

public enum VSSCombinator: Sendable, Equatable, Hashable {
    case descendant
    case child
    case nextSibling
    case subsequentSibling
}

public struct VSSComplexSelectorSegment: Sendable, Equatable, Hashable {
    public let combinator: VSSCombinator
    public let compound: VSSCompoundSelector

    public init(combinator: VSSCombinator, compound: VSSCompoundSelector) {
        self.combinator = combinator
        self.compound = compound
    }
}

public struct VSSComplexSelector: Sendable, Equatable, Hashable {
    public let head: VSSCompoundSelector
    public let tail: [VSSComplexSelectorSegment]
    public let specificity: VSSSpecificity

    public init(head: VSSCompoundSelector, tail: [VSSComplexSelectorSegment] = []) {
        self.head = head
        self.tail = tail
        var spec = head.specificity
        for segment in tail {
            spec += segment.compound.specificity
        }
        self.specificity = spec
    }

    public var rightmostCompound: VSSCompoundSelector {
        tail.last?.compound ?? head
    }
}

public struct VSSRelativeSelector: Sendable, Equatable, Hashable {
    public let leadingCombinator: VSSCombinator
    public let selector: VSSComplexSelector
    public let specificity: VSSSpecificity

    public init(leadingCombinator: VSSCombinator, selector: VSSComplexSelector) {
        self.leadingCombinator = leadingCombinator
        self.selector = selector
        self.specificity = selector.specificity
    }
}

// MARK: - Media Query AST (§9.2)

public enum VSSComparisonOp: String, Sendable, Equatable, Hashable {
    case lessThan = "<"
    case lessThanOrEqual = "<="
    case greaterThan = ">"
    case greaterThanOrEqual = ">="
    case equal = "="

    public var flipped: VSSComparisonOp {
        switch self {
        case .lessThan: return .greaterThan
        case .lessThanOrEqual: return .greaterThanOrEqual
        case .greaterThan: return .lessThan
        case .greaterThanOrEqual: return .lessThanOrEqual
        case .equal: return .equal
        }
    }
}

public struct VSSMediaRangeComparison: Sendable, Equatable, Hashable {
    public let op: VSSComparisonOp
    public let value: String

    public init(op: VSSComparisonOp, value: String) {
        self.op = op
        self.value = value
    }
}

public enum VSSMediaFeature: Sendable, Equatable, Hashable {
    case boolean(name: String)
    case exact(name: String, value: String)
    case range(name: String, comparisons: [VSSMediaRangeComparison])
}

public indirect enum VSSMediaCondition: Sendable, Equatable, Hashable {
    case feature(VSSMediaFeature)
    case not(VSSMediaCondition)
    case and([VSSMediaCondition])
    case or([VSSMediaCondition])
    case invalid
}

public enum VSSMediaType: Sendable, Equatable, Hashable {
    case all
    case screen
    case print
    case speech
    case other(String)
}

public struct VSSMediaQuery: Sendable, Equatable, Hashable {
    public let negated: Bool
    public let mediaType: VSSMediaType?
    public let condition: VSSMediaCondition?
    public let isInvalid: Bool

    public init(
        negated: Bool = false,
        mediaType: VSSMediaType? = nil,
        condition: VSSMediaCondition? = nil,
        isInvalid: Bool = false
    ) {
        self.negated = negated
        self.mediaType = mediaType
        self.condition = condition
        self.isInvalid = isInvalid
    }
}

public struct VSSMediaQueryList: Sendable, Equatable, Hashable {
    public let queries: [VSSMediaQuery]
    let rawSource: String?

    public init(queries: [VSSMediaQuery]) {
        self.queries = queries
        self.rawSource = nil
    }

    init(queries: [VSSMediaQuery], rawSource: String?) {
        self.queries = queries
        self.rawSource = rawSource
    }
}

// MARK: - Supports Condition AST (§9.3)

public indirect enum VSSSupportsCondition: Sendable, Equatable, Hashable {
    case element(String)
    case modifier(name: String, arguments: String?, normalizedQuery: String)
    case not(VSSSupportsCondition)
    case and([VSSSupportsCondition])
    case or([VSSSupportsCondition])
    case invalid
}

// MARK: - Stylesheet & Rule AST (§6, §9, §10)

public enum VSSLayerTarget: Sendable, Equatable, Hashable {
    case named([String])
    case anonymous
}

public struct VSSImportRule: Sendable, Equatable {
    public let rawURL: String
    public let resolvedURL: URL?
    public let layer: VSSLayerTarget?
    public let supportsCondition: VSSSupportsCondition?
    public let mediaQuery: VSSMediaQueryList?

    public init(
        rawURL: String,
        resolvedURL: URL?,
        layer: VSSLayerTarget? = nil,
        supportsCondition: VSSSupportsCondition? = nil,
        mediaQuery: VSSMediaQueryList? = nil
    ) {
        self.rawURL = rawURL
        self.resolvedURL = resolvedURL
        self.layer = layer
        self.supportsCondition = supportsCondition
        self.mediaQuery = mediaQuery
    }
}

public struct VSSCustomPropertyDeclaration: Sendable, Equatable {
    public let name: String
    public let value: String

    public init(name: String, value: String) {
        self.name = name
        self.value = value
    }
}

public enum VSSRuleStatement: Sendable, Equatable {
    case reset
    case modifier(String)
}

public struct VSSStyleRule: Sendable, Equatable {
    public let selectors: [VSSComplexSelector]
    public let customProperties: [VSSCustomPropertyDeclaration]
    public let statements: [VSSRuleStatement]

    public init(
        selectors: [VSSComplexSelector],
        customProperties: [VSSCustomPropertyDeclaration] = [],
        statements: [VSSRuleStatement] = []
    ) {
        self.selectors = selectors
        self.customProperties = customProperties
        self.statements = statements
    }
}

public enum VSSStylesheetItem: Sendable, Equatable {
    case importRule(VSSImportRule)
    case layerStatement([[String]])
    case layerBlock(target: VSSLayerTarget, items: [VSSStylesheetItem])
    case mediaBlock(query: VSSMediaQueryList, items: [VSSStylesheetItem])
    case supportsBlock(condition: VSSSupportsCondition, items: [VSSStylesheetItem])
    case fontFace(FyreFontFacePayload)
    case styleRule(VSSStyleRule)
}

public struct VSSParsedStylesheet: Sendable, Equatable {
    public let items: [VSSStylesheetItem]
    public let fontFaces: [FyreFontFacePayload]
    public let diagnostics: [VSSDiagnostic]

    public init(
        items: [VSSStylesheetItem] = [],
        fontFaces: [FyreFontFacePayload] = [],
        diagnostics: [VSSDiagnostic] = []
    ) {
        self.items = items
        self.fontFaces = fontFaces
        self.diagnostics = diagnostics
    }
}

// MARK: - Framework-Agnostic VSS 1.0 Core Parser (Delegated to CCraneMock)

/// Framework-agnostic parser for View Style Sheets (VSS) 1.0 Core, delegating comment
/// stripping, URL sanitization, stylesheet parsing, and inline style parsing to `CCraneMock`.
public enum LocalVSSParser {
    /// Parses a complete VSS 1.0 stylesheet source via `crane_vss_parse` in `CCraneMock`.
    public static func parse(_ source: String, baseURL: URL? = nil) -> VSSParsedStylesheet {
        let baseStr = baseURL?.absoluteString ?? ""
        var outWire = crane_owned_bytes_t()
        let status = withCraneBytes(source) { cssBytes in
            withCraneBytes(baseStr) { baseBytes in
                crane_vss_parse(cssBytes, baseBytes, &outWire)
            }
        }
        defer { crane_bytes_free(outWire) }

        guard status == CRANE_MOCK_OK else {
            return VSSParsedStylesheet()
        }
        var decoder = CraneWireDecoder(owned: outWire)
        guard let summary = try? decoder.readVSSParsedSummary() else {
            return VSSParsedStylesheet()
        }

        let items: [VSSStylesheetItem]
        if summary.topLevelItemCount == 0 {
            items = []
        } else {
            items = extractTopLevelItems(source: source, baseURL: baseURL, fontFaces: summary.fontFaces)
        }
        return VSSParsedStylesheet(
            items: items,
            fontFaces: summary.fontFaces,
            diagnostics: summary.diagnostics
        )
    }

    /// Parses an inline `style="..."` attribute via `crane_vss_parse_inline_style` in `CCraneMock`.
    public static func parseInlineStyle(
        _ rawStyle: String
    ) -> (
        customProperties: [VSSCustomPropertyDeclaration],
        statements: [VSSRuleStatement],
        diagnostics: [VSSDiagnostic]
    ) {
        var outWire = crane_owned_bytes_t()
        let status = withCraneBytes(rawStyle) { styleBytes in
            crane_vss_parse_inline_style(styleBytes, &outWire)
        }
        defer { crane_bytes_free(outWire) }
        guard status == CRANE_MOCK_OK else {
            return ([], [], [])
        }
        var decoder = CraneWireDecoder(owned: outWire)
        guard let parsed = try? decoder.readVSSInlineStyle() else {
            return ([], [], [])
        }
        return (parsed.customProperties, parsed.statements, parsed.diagnostics)
    }

    /// Strips an optional leading UTF-8 BOM and all `/* ... */` block comments via
    /// `crane_vss_strip_comments` in `CCraneMock`.
    public static func stripBOMAndComments(_ source: String) -> String {
        var outClean = crane_owned_bytes_t()
        let status = withCraneBytes(source) { cssBytes in
            crane_vss_strip_comments(cssBytes, &outClean)
        }
        defer { crane_bytes_free(outClean) }
        guard status == CRANE_MOCK_OK else {
            return source
        }
        return craneOwnedBytesToString(outClean)
    }

    /// Resolves `rawURL` against `baseURL` and enforces VSS 1.0 §2.3 URL scheme safety
    /// via `crane_vss_resolve_url_ex` in `CCraneMock`.
    public static func resolveAndSanitizeURL(
        _ rawURL: String,
        baseURL: URL?,
        allowDataScheme: Bool = false
    ) -> URL? {
        let baseStr = baseURL?.absoluteString ?? ""
        var outResolved = crane_owned_bytes_t()
        let status = withCraneBytes(rawURL) { rawBytes in
            withCraneBytes(baseStr) { baseBytes in
                crane_vss_resolve_url_ex(rawBytes, baseBytes, allowDataScheme, &outResolved)
            }
        }
        defer { crane_bytes_free(outResolved) }
        guard status == CRANE_MOCK_OK else {
            return nil
        }
        let resolvedStr = craneOwnedBytesToString(outResolved)
        guard !resolvedStr.isEmpty else {
            return nil
        }
        return URL(string: resolvedStr)
    }

    // MARK: - Standalone Public Sub-Parsers

    /// Parses a comma-separated CSS selector list (exact case-sensitive matching).
    public static func parseSelectorList(
        _ source: String,
        allowNesting: Bool = false
    ) -> [VSSComplexSelector]? {
        var parser = LightweightSelectorParser(source, allowNesting: allowNesting, depth: 0)
        return parser.parseComplexSelectorList(forgiving: false)
    }

    /// Parses a CSS Media Queries Level 4/5 query list (evaluated by Zig `crane_vss_resolve`).
    public static func parseMediaQueryList(_ source: String) -> VSSMediaQueryList {
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        return VSSMediaQueryList(queries: [], rawSource: trimmed)
    }

    /// Parses a VSS `@supports` condition expression (§9.3), supporting `not`, `and`, `or`,
    /// parenthesized grouping, `element(Tag)`, and `modifier(args)` up to `LocalVSSLimits.maxNestingDepth`.
    public static func parseSupportsCondition(
        _ source: String,
        allowBareQuery: Bool = false
    ) -> VSSSupportsCondition {
        var parser = SupportsConditionParser(source, allowBareQuery: allowBareQuery)
        return parser.parse()
    }

    private struct SupportsConditionParser {
        let chars: [Character]
        let count: Int
        var index: Int = 0
        let allowBareQuery: Bool

        init(_ source: String, allowBareQuery: Bool) {
            self.chars = Array(source)
            self.count = chars.count
            self.allowBareQuery = allowBareQuery
        }

        mutating func parse() -> VSSSupportsCondition {
            skipWS()
            guard index < count else { return .invalid }
            let result = parseCondition(depth: 0)
            skipWS()
            guard index == count else { return .invalid }
            return result
        }

        private mutating func skipWS() {
            while index < count, chars[index].isWhitespace || chars[index].isNewline {
                index += 1
            }
        }

        private mutating func peekKeyword(_ keyword: String) -> Bool {
            let saved = index
            skipWS()
            let kwChars = Array(keyword)
            guard index + kwChars.count <= count else {
                index = saved
                return false
            }
            for i in 0..<kwChars.count {
                if chars[index + i].lowercased() != kwChars[i].lowercased() {
                    index = saved
                    return false
                }
            }
            let after = index + kwChars.count
            if after < count {
                let next = chars[after]
                if next.isLetter || next.isNumber || next == "_" || next == "-" {
                    index = saved
                    return false
                }
            }
            index = after
            return true
        }

        private mutating func parseCondition(depth: Int) -> VSSSupportsCondition {
            guard depth <= LocalVSSLimits.maxNestingDepth else { return .invalid }
            skipWS()
            if peekKeyword("not") {
                skipWS()
                guard index < count, chars[index] == "(" else { return .invalid }
                let inner = parseInParens(depth: depth + 1)
                return inner == .invalid ? .invalid : .not(inner)
            }

            let first = parsePrimary(depth: depth)
            if first == .invalid { return .invalid }

            skipWS()
            var mode: String? = nil
            var items: [VSSSupportsCondition] = [first]
            while index < count {
                if peekKeyword("and") {
                    if let existing = mode, existing != "and" { return .invalid }
                    mode = "and"
                } else if peekKeyword("or") {
                    if let existing = mode, existing != "or" { return .invalid }
                    mode = "or"
                } else {
                    break
                }
                skipWS()
                guard index < count, chars[index] == "(" else { return .invalid }
                let next = parseInParens(depth: depth + 1)
                if next == .invalid { return .invalid }
                items.append(next)
                skipWS()
            }

            if mode == "and" { return .and(items) }
            if mode == "or" { return .or(items) }
            return first
        }

        private mutating func parsePrimary(depth: Int) -> VSSSupportsCondition {
            skipWS()
            guard index < count else { return .invalid }
            if chars[index] == "(" {
                return parseInParens(depth: depth + 1)
            }
            if allowBareQuery {
                let start = index
                while index < count { index += 1 }
                return parseAtom(String(chars[start..<index]))
            }
            return .invalid
        }

        private mutating func parseInParens(depth: Int) -> VSSSupportsCondition {
            guard depth <= LocalVSSLimits.maxNestingDepth else { return .invalid }
            guard index < count, chars[index] == "(" else { return .invalid }
            index += 1
            let start = index
            var parenDepth = 1
            var inQuote: Character? = nil
            var escaped = false
            while index < count && parenDepth > 0 {
                let ch = chars[index]
                if let q = inQuote {
                    if escaped { escaped = false }
                    else if ch == "\\" { escaped = true }
                    else if ch == q { inQuote = nil }
                } else if ch == "\"" || ch == "'" {
                    inQuote = ch
                } else if ch == "(" {
                    parenDepth += 1
                } else if ch == ")" {
                    parenDepth -= 1
                    if parenDepth == 0 {
                        let inner = String(chars[start..<index]).trimmingCharacters(in: .whitespacesAndNewlines)
                        index += 1
                        return parseParenContent(inner, depth: depth)
                    }
                }
                index += 1
            }
            return .invalid
        }

        private func parseParenContent(_ inner: String, depth: Int) -> VSSSupportsCondition {
            guard !inner.isEmpty, depth <= LocalVSSLimits.maxNestingDepth else { return .invalid }
            // Check if inner is a compound condition (`not (...)`, `(...) and (...)`, `(...) or (...)`, `((...))`).
            let lower = inner.lowercased()
            if inner.hasPrefix("(") || lower.hasPrefix("not ") || lower.hasPrefix("not(") {
                var sub = SupportsConditionParser(inner, allowBareQuery: false)
                let parsed = sub.parseCondition(depth: depth + 1)
                sub.skipWS()
                if sub.index == sub.count && parsed != .invalid {
                    return parsed
                }
            }
            return parseAtom(inner)
        }

        private func parseAtom(_ raw: String) -> VSSSupportsCondition {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return .invalid }
            if trimmed.hasPrefix("element("), trimmed.hasSuffix(")") {
                let name = String(trimmed.dropFirst(8).dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
                return name.isEmpty ? .invalid : .element(name)
            }
            if let open = trimmed.firstIndex(of: "("), trimmed.hasSuffix(")") {
                let name = String(trimmed[..<open]).trimmingCharacters(in: .whitespacesAndNewlines)
                let args = String(trimmed[trimmed.index(after: open)..<trimmed.index(before: trimmed.endIndex)])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty,
                      name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }) else {
                    return .invalid
                }
                let argOpt: String? = args.isEmpty ? nil : args
                let norm = argOpt.map { "\(name)(\($0))" } ?? "\(name)()"
                return .modifier(name: name, arguments: argOpt, normalizedQuery: norm)
            }
            return .invalid
        }
    }

    // MARK: - Top-Level Item & @import URL Extraction (Backed by Zig Strip + Resolve + Inline Parser)

    /// Extracts `@import` resolved URLs from a stylesheet source so `LocalVSSEngine.compile`
    /// can preload them via a Swift `importLoader` into the `crane_vss_resolve` registry.
    static func extractImportURLs(from source: String, baseURL: URL?) -> [URL] {
        let cleaned = stripBOMAndComments(source)
        let chars = Array(cleaned)
        let count = chars.count
        var index = 0
        var urls: [URL] = []

        func skipWS() {
            while index < count, chars[index].isWhitespace || chars[index].isNewline {
                index += 1
            }
        }

        while index < count {
            skipWS()
            guard index < count else { break }
            if chars[index] == "@" {
                let start = index
                index += 1
                var kw = ""
                while index < count, chars[index].isLetter || chars[index] == "-" {
                    kw.append(chars[index])
                    index += 1
                }
                let lower = kw.lowercased()
                let preludeStart = index
                var braceDepth = 0
                var parenDepth = 0
                var inQuote: Character? = nil
                var escaped = false
                var endedWithBlock = false
                while index < count {
                    let ch = chars[index]
                    if let q = inQuote {
                        if escaped { escaped = false }
                        else if ch == "\\" { escaped = true }
                        else if ch == q { inQuote = nil }
                        index += 1
                        continue
                    }
                    if ch == "\"" || ch == "'" {
                        inQuote = ch
                        index += 1
                        continue
                    }
                    if ch == "(" { parenDepth += 1; index += 1; continue }
                    if ch == ")" { parenDepth = max(0, parenDepth - 1); index += 1; continue }
                    if parenDepth == 0 {
                        if ch == ";" && braceDepth == 0 {
                            let prelude = String(chars[preludeStart..<index])
                            index += 1
                            if lower == "import",
                               let raw = extractFirstImportURL(from: prelude),
                               let resolved = resolveAndSanitizeURL(raw, baseURL: baseURL, allowDataScheme: false) {
                                urls.append(resolved)
                            }
                            break
                        }
                        if ch == "{" {
                            endedWithBlock = true
                            braceDepth += 1
                            index += 1
                            continue
                        }
                        if ch == "}" {
                            braceDepth -= 1
                            index += 1
                            if braceDepth <= 0 { break }
                            continue
                        }
                    }
                    index += 1
                }
                if lower != "charset" && lower != "import" && !(lower == "layer" && !endedWithBlock) {
                    // Stop scanning for @import once non-import rules begin (§9.5)
                    break
                }
                _ = start
            } else {
                break
            }
        }
        return urls
    }

    private static func extractFirstImportURL(from prelude: String) -> String? {
        let trimmed = prelude.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let chars = Array(trimmed)
        if chars[0] == "\"" || chars[0] == "'" {
            let q = chars[0]
            var i = 1
            var out = ""
            var esc = false
            while i < chars.count {
                let c = chars[i]
                if esc { out.append(c); esc = false }
                else if c == "\\" { esc = true }
                else if c == q { return out }
                else { out.append(c) }
                i += 1
            }
            return nil
        }
        let lowerPrefix = trimmed.prefix(4).lowercased()
        if lowerPrefix == "url(" {
            var i = 4
            while i < chars.count && chars[i].isWhitespace { i += 1 }
            if i < chars.count && (chars[i] == "\"" || chars[i] == "'") {
                let q = chars[i]
                i += 1
                var out = ""
                var esc = false
                while i < chars.count {
                    let c = chars[i]
                    if esc { out.append(c); esc = false }
                    else if c == "\\" { esc = true }
                    else if c == q { return out }
                    else { out.append(c) }
                    i += 1
                }
                return nil
            }
            var out = ""
            while i < chars.count && chars[i] != ")" {
                out.append(chars[i])
                i += 1
            }
            return out.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return nil
    }

    private static func extractTopLevelItems(
        source: String,
        baseURL: URL?,
        fontFaces: [FyreFontFacePayload]
    ) -> [VSSStylesheetItem] {
        let cleaned = stripBOMAndComments(source)
        let chars = Array(cleaned)
        let count = chars.count
        var index = 0
        var items: [VSSStylesheetItem] = []
        var fontFaceIdx = 0
        var canAcceptImport = true

        func skipWS() {
            while index < count, chars[index].isWhitespace || chars[index].isNewline {
                index += 1
            }
        }

        func readBalancedBlock() -> String {
            // Assumes chars[index] == "{"
            index += 1
            let bodyStart = index
            var depth = 1
            var inQuote: Character? = nil
            var escaped = false
            while index < count && depth > 0 {
                let ch = chars[index]
                if let q = inQuote {
                    if escaped { escaped = false }
                    else if ch == "\\" { escaped = true }
                    else if ch == q { inQuote = nil }
                } else if ch == "\"" || ch == "'" {
                    inQuote = ch
                } else if ch == "{" {
                    depth += 1
                } else if ch == "}" {
                    depth -= 1
                    if depth == 0 {
                        let body = String(chars[bodyStart..<index])
                        index += 1
                        return body
                    }
                }
                index += 1
            }
            return String(chars[bodyStart..<index])
        }

        while index < count {
            skipWS()
            guard index < count else { break }

            if chars[index] == "@" {
                index += 1
                var kw = ""
                while index < count, chars[index].isLetter || chars[index] == "-" {
                    kw.append(chars[index])
                    index += 1
                }
                let lower = kw.lowercased()
                let preludeStart = index
                var parenDepth = 0
                var inQuote: Character? = nil
                var escaped = false
                var foundBrace = false
                while index < count {
                    let ch = chars[index]
                    if let q = inQuote {
                        if escaped { escaped = false }
                        else if ch == "\\" { escaped = true }
                        else if ch == q { inQuote = nil }
                        index += 1
                        continue
                    }
                    if ch == "\"" || ch == "'" {
                        inQuote = ch
                        index += 1
                        continue
                    }
                    if ch == "(" { parenDepth += 1; index += 1; continue }
                    if ch == ")" { parenDepth = max(0, parenDepth - 1); index += 1; continue }
                    if parenDepth == 0 && (ch == ";" || ch == "{") {
                        foundBrace = (ch == "{")
                        break
                    }
                    index += 1
                }
                let prelude = String(chars[preludeStart..<index]).trimmingCharacters(in: .whitespacesAndNewlines)
                if foundBrace {
                    let body = readBalancedBlock()
                    canAcceptImport = false
                    switch lower {
                    case "font-face":
                        if fontFaceIdx < fontFaces.count {
                            items.append(.fontFace(fontFaces[fontFaceIdx]))
                            fontFaceIdx += 1
                        }
                    case "media":
                        let mq = parseMediaQueryList(prelude)
                        items.append(.mediaBlock(query: mq, items: []))
                    case "supports":
                        let sc = parseSupportsCondition(prelude)
                        items.append(.supportsBlock(condition: sc, items: []))
                    case "layer":
                        let target: VSSLayerTarget = prelude.isEmpty
                            ? .anonymous
                            : .named(prelude.split(separator: ".").map(String.init))
                        items.append(.layerBlock(target: target, items: []))
                    default:
                        _ = body
                    }
                } else {
                    if index < count && chars[index] == ";" { index += 1 }
                    switch lower {
                    case "charset":
                        break
                    case "import":
                        if canAcceptImport,
                           let raw = extractFirstImportURL(from: prelude),
                           let resolved = resolveAndSanitizeURL(raw, baseURL: baseURL, allowDataScheme: false) {
                            items.append(.importRule(VSSImportRule(rawURL: raw, resolvedURL: resolved)))
                        }
                    case "layer":
                        let names = prelude
                            .split(separator: ",")
                            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ".").map(String.init) }
                            .filter { !$0.isEmpty }
                        if !names.isEmpty {
                            items.append(.layerStatement(names))
                        }
                    default:
                        canAcceptImport = false
                    }
                }
                continue
            }

            // Style rule prelude up to `{`
            canAcceptImport = false
            let selStart = index
            var parenDepth = 0
            var bracketDepth = 0
            var inQuote: Character? = nil
            var escaped = false
            var foundBrace = false
            while index < count {
                let ch = chars[index]
                if let q = inQuote {
                    if escaped { escaped = false }
                    else if ch == "\\" { escaped = true }
                    else if ch == q { inQuote = nil }
                    index += 1
                    continue
                }
                if ch == "\"" || ch == "'" {
                    inQuote = ch
                    index += 1
                    continue
                }
                if ch == "(" { parenDepth += 1; index += 1; continue }
                if ch == ")" { parenDepth = max(0, parenDepth - 1); index += 1; continue }
                if ch == "[" { bracketDepth += 1; index += 1; continue }
                if ch == "]" { bracketDepth = max(0, bracketDepth - 1); index += 1; continue }
                if parenDepth == 0 && bracketDepth == 0 {
                    if ch == "{" {
                        foundBrace = true
                        break
                    }
                    if ch == ";" {
                        index += 1
                        break
                    }
                }
                index += 1
            }
            guard foundBrace else { continue }
            let selectorSrc = String(chars[selStart..<index]).trimmingCharacters(in: .whitespacesAndNewlines)
            let body = readBalancedBlock()
            let selectors = parseSelectorList(selectorSrc) ?? []
            let bodyParsed = parseInlineStyle(body)
            if !selectors.isEmpty || !bodyParsed.statements.isEmpty || !bodyParsed.customProperties.isEmpty {
                items.append(
                    .styleRule(
                        VSSStyleRule(
                            selectors: selectors,
                            customProperties: bodyParsed.customProperties,
                            statements: bodyParsed.statements
                        )
                    )
                )
            }
        }
        return items
    }

    // MARK: - Lightweight CSS Selectors Level 4 Parser (Specificity & Standalone API)

    private struct LightweightSelectorParser {
        let chars: [Character]
        let count: Int
        var index: Int = 0
        let allowNesting: Bool
        let depth: Int

        init(_ source: String, allowNesting: Bool, depth: Int) {
            self.chars = Array(source)
            self.count = chars.count
            self.allowNesting = allowNesting
            self.depth = depth
        }

        private mutating func skipWS() {
            while index < count, chars[index].isWhitespace || chars[index].isNewline {
                index += 1
            }
        }

        private func isIdentChar(_ ch: Character) -> Bool {
            ch.isLetter || ch.isNumber || ch == "_" || ch == "-"
        }

        private mutating func readIdent() -> String? {
            let start = index
            while index < count, isIdentChar(chars[index]) {
                index += 1
            }
            return index > start ? String(chars[start..<index]) : nil
        }

        private mutating func readBalancedParens() -> String? {
            guard index < count, chars[index] == "(" else { return nil }
            index += 1
            let start = index
            var depth = 1
            var inQuote: Character? = nil
            var esc = false
            while index < count && depth > 0 {
                let ch = chars[index]
                if let q = inQuote {
                    if esc { esc = false }
                    else if ch == "\\" { esc = true }
                    else if ch == q { inQuote = nil }
                } else if ch == "\"" || ch == "'" {
                    inQuote = ch
                } else if ch == "(" {
                    depth += 1
                } else if ch == ")" {
                    depth -= 1
                    if depth == 0 {
                        let content = String(chars[start..<index])
                        index += 1
                        return content
                    }
                }
                index += 1
            }
            return nil
        }

        mutating func parseComplexSelectorList(forgiving: Bool) -> [VSSComplexSelector]? {
            guard depth <= LocalVSSLimits.maxNestingDepth else { return nil }
            var results: [VSSComplexSelector] = []
            while index < count {
                skipWS()
                guard index < count else { break }
                if let sel = parseComplexSelector() {
                    results.append(sel)
                } else if !forgiving {
                    return nil
                } else {
                    while index < count && chars[index] != "," { index += 1 }
                }
                skipWS()
                if index < count {
                    if chars[index] == "," {
                        index += 1
                    } else {
                        return forgiving ? results : nil
                    }
                }
            }
            return results.isEmpty ? nil : results
        }

        private mutating func parseComplexSelector() -> VSSComplexSelector? {
            skipWS()
            guard let head = parseCompoundSelector() else { return nil }
            var tail: [VSSComplexSelectorSegment] = []

            while index < count {
                let wsStart = index
                skipWS()
                guard index < count, chars[index] != "," else { break }

                let combinator: VSSCombinator
                switch chars[index] {
                case ">":
                    combinator = .child
                    index += 1
                    skipWS()
                case "+":
                    combinator = .nextSibling
                    index += 1
                    skipWS()
                case "~":
                    combinator = .subsequentSibling
                    index += 1
                    skipWS()
                default:
                    guard index > wsStart else { return nil }
                    combinator = .descendant
                }

                guard let nextCompound = parseCompoundSelector() else { return nil }
                tail.append(VSSComplexSelectorSegment(combinator: combinator, compound: nextCompound))
            }

            return VSSComplexSelector(head: head, tail: tail)
        }

        private mutating func parseCompoundSelector() -> VSSCompoundSelector? {
            var simples: [VSSSimpleSelector] = []
            var pseudoElement: VSSPseudoElement? = nil

            while index < count {
                let ch = chars[index]
                if ch.isWhitespace || ch.isNewline || ch == "," || ch == ">" || ch == "+" || ch == "~" {
                    break
                }
                switch ch {
                case "*":
                    index += 1
                    simples.append(.universal)
                case "&":
                    guard allowNesting else { return nil }
                    index += 1
                    simples.append(.nestingParent)
                case "#":
                    index += 1
                    guard let name = readIdent() else { return nil }
                    simples.append(.id(name))
                case ".":
                    index += 1
                    guard let name = readIdent() else { return nil }
                    simples.append(.className(name))
                case "[":
                    guard let attr = parseAttributeSelector() else { return nil }
                    simples.append(attr)
                case ":":
                    index += 1
                    if index < count && chars[index] == ":" {
                        index += 1
                        guard let peName = readIdent()?.lowercased(), peName == "slot",
                              let arg = readBalancedParens()?.trimmingCharacters(in: .whitespacesAndNewlines),
                              !arg.isEmpty else {
                            return nil
                        }
                        pseudoElement = .slot(arg)
                    } else {
                        guard let pc = parsePseudoClass() else { return nil }
                        simples.append(.pseudoClass(pc))
                    }
                default:
                    if isIdentChar(ch) {
                        guard let tag = readIdent() else { return nil }
                        simples.append(.type(tag))
                    } else {
                        return nil
                    }
                }
            }

            guard !simples.isEmpty || pseudoElement != nil else { return nil }
            return VSSCompoundSelector(simples: simples, pseudoElement: pseudoElement)
        }

        private mutating func parseAttributeSelector() -> VSSSimpleSelector? {
            guard index < count, chars[index] == "[" else { return nil }
            index += 1
            skipWS()
            guard let name = readIdent() else { return nil }
            skipWS()
            guard index < count else { return nil }
            if chars[index] == "]" {
                index += 1
                return .attribute(name: name, op: .exists, value: nil, caseSensitivity: .sensitive)
            }
            let op: VSSAttributeOperator
            if chars[index] == "=" {
                op = .equals
                index += 1
            } else if index + 1 < count, chars[index + 1] == "=" {
                switch chars[index] {
                case "~": op = .includes
                case "|": op = .dashMatch
                case "^": op = .prefix
                case "$": op = .suffix
                case "*": op = .substring
                default: return nil
                }
                index += 2
            } else {
                return nil
            }
            skipWS()
            guard index < count else { return nil }
            var value = ""
            if chars[index] == "\"" || chars[index] == "'" {
                let q = chars[index]
                index += 1
                var esc = false
                while index < count {
                    let c = chars[index]
                    index += 1
                    if esc { value.append(c); esc = false }
                    else if c == "\\" { esc = true }
                    else if c == q { break }
                    else { value.append(c) }
                }
            } else {
                while index < count && !chars[index].isWhitespace && chars[index] != "]" {
                    value.append(chars[index])
                    index += 1
                }
            }
            skipWS()
            var sensitivity: VSSAttributeCaseSensitivity = .sensitive
            if index < count && (chars[index] == "i" || chars[index] == "I") {
                sensitivity = .insensitive
                index += 1
                skipWS()
            } else if index < count && (chars[index] == "s" || chars[index] == "S") {
                sensitivity = .sensitive
                index += 1
                skipWS()
            }
            guard index < count, chars[index] == "]" else { return nil }
            index += 1
            return .attribute(name: name, op: op, value: value, caseSensitivity: sensitivity)
        }

        private mutating func parsePseudoClass() -> VSSPseudoClass? {
            guard let name = readIdent()?.lowercased() else { return nil }
            switch name {
            case "root": return .root
            case "first-child": return .firstChild
            case "last-child": return .lastChild
            case "only-child": return .onlyChild
            case "empty": return .empty
            case "hover": return .hover
            case "active": return .active
            case "focus": return .focus
            case "focus-visible": return .focusVisible
            case "focus-within": return .focusWithin
            case "disabled": return .disabled
            case "enabled": return .enabled
            case "checked": return .checked
            case "invalid": return .invalid
            case "placeholder-shown": return .placeholderShown
            case "is", "where", "not":
                guard let arg = readBalancedParens() else { return nil }
                var sub = LightweightSelectorParser(arg, allowNesting: allowNesting, depth: depth + 1)
                let list = sub.parseComplexSelectorList(forgiving: name != "not") ?? []
                if name == "not" && list.isEmpty { return nil }
                switch name {
                case "is": return .isSelectors(list)
                case "where": return .whereSelectors(list)
                default: return .notSelectors(list)
                }
            case "has":
                guard let arg = readBalancedParens() else { return nil }
                let trimmed = arg.trimmingCharacters(in: .whitespacesAndNewlines)
                var comb: VSSCombinator = .descendant
                var rest = trimmed
                if rest.hasPrefix(">") { comb = .child; rest = String(rest.dropFirst()) }
                else if rest.hasPrefix("+") { comb = .nextSibling; rest = String(rest.dropFirst()) }
                else if rest.hasPrefix("~") { comb = .subsequentSibling; rest = String(rest.dropFirst()) }
                var sub = LightweightSelectorParser(rest, allowNesting: allowNesting, depth: depth + 1)
                guard let list = sub.parseComplexSelectorList(forgiving: true) else { return nil }
                return .hasSelectors(list.map { VSSRelativeSelector(leadingCombinator: comb, selector: $0) })
            case "nth-child", "nth-last-child":
                guard let arg = readBalancedParens() else { return nil }
                let expr = parseNthExpression(arg)
                return name == "nth-child" ? .nthChild(expr) : .nthLastChild(expr)
            default:
                return nil
            }
        }

        private func parseNthExpression(_ raw: String) -> VSSNthExpression {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            var formulaPart = trimmed
            var ofSelectors: [VSSComplexSelector]? = nil

            if let ofRange = trimmed.range(of: " of ", options: .caseInsensitive) {
                formulaPart = String(trimmed[..<ofRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                let selStr = String(trimmed[ofRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                var sub = LightweightSelectorParser(selStr, allowNesting: allowNesting, depth: depth + 1)
                ofSelectors = sub.parseComplexSelectorList(forgiving: false)
            }

            let compact = formulaPart.lowercased().filter { !$0.isWhitespace }
            if compact == "odd" {
                return VSSNthExpression(a: 2, b: 1, ofSelectors: ofSelectors)
            }
            if compact == "even" {
                return VSSNthExpression(a: 2, b: 0, ofSelectors: ofSelectors)
            }
            if let nIdx = compact.firstIndex(of: "n") {
                let aStr = String(compact[..<nIdx])
                let bStr = String(compact[compact.index(after: nIdx)...])
                let a: Int
                if aStr.isEmpty || aStr == "+" { a = 1 }
                else if aStr == "-" { a = -1 }
                else { a = Int(aStr) ?? 0 }
                let b = bStr.isEmpty ? 0 : (Int(bStr) ?? 0)
                return VSSNthExpression(a: a, b: b, ofSelectors: ofSelectors)
            }
            return VSSNthExpression(a: 0, b: Int(compact) ?? 0, ofSelectors: ofSelectors)
        }
    }
}
