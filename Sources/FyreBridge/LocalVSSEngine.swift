import CCraneMock
import Foundation
import Synchronization

// MARK: - Memoized @supports Capability Cache (§9.3)

/// Thread-safe, lock-disciplined memoization cache for VSS `@supports (...)` queries (§9.3).
///
/// Never holds its internal mutex while invoking ``FyreDialectCapabilities/supportsModifierSignature``.
public final class VSSSupportsCache: Sendable {
    private let storage = Mutex<[String: Bool]>([:])

    public init() {}

    /// Clears all memoized `@supports` probe results.
    public func clear() {
        storage.withLock { $0.removeAll(keepingCapacity: false) }
    }

    /// Evaluates a parsed ``VSSSupportsCondition`` against `capabilities`, memoizing every
    /// element, bare modifier, and signature-level probe result by normalized query string.
    public func evaluate(
        _ condition: VSSSupportsCondition,
        capabilities: FyreDialectCapabilities?
    ) -> Bool {
        switch condition {
        case .invalid:
            return false

        case let .not(inner):
            if case .invalid = inner {
                return false
            }
            return !evaluate(inner, capabilities: capabilities)

        case let .and(items):
            guard !items.isEmpty else { return false }
            for item in items {
                if !evaluate(item, capabilities: capabilities) {
                    return false
                }
            }
            return true

        case let .or(items):
            guard !items.isEmpty else { return false }
            for item in items {
                if evaluate(item, capabilities: capabilities) {
                    return true
                }
            }
            return false

        case let .element(tagName):
            guard let capabilities else { return false }
            let key = "element:\(tagName)"
            if let cached = storage.withLock({ $0[key] }) {
                return cached
            }
            let supported = capabilities.supportedElements.contains(tagName)
            storage.withLock { $0[key] = supported }
            return supported

        case let .modifier(name, arguments, normalizedQuery):
            guard let capabilities else { return false }
            if arguments == nil {
                let key = "mod:\(normalizedQuery)"
                if let cached = storage.withLock({ $0[key] }) {
                    return cached
                }
                let supported = capabilities.supportedModifiers.contains(name)
                storage.withLock { $0[key] = supported }
                return supported
            } else {
                return evaluateSignatureProbe(
                    normalizedQuery,
                    probe: capabilities.supportsModifierSignature,
                    fallbackSupportedModifiers: capabilities.supportedModifiers
                )
            }
        }
    }

    func evaluateSignatureProbe(
        _ normalizedQuery: String,
        probe: (@Sendable (String) -> Bool)?,
        fallbackSupportedModifiers: Set<String>
    ) -> Bool {
        let key = "sig:\(normalizedQuery)"
        if let cached = storage.withLock({ $0[key] }) {
            return cached
        }
        let supported: Bool
        if let probe {
            supported = probe(normalizedQuery)
        } else {
            let name = normalizedQuery.prefix { $0 != "(" }
            supported = fallbackSupportedModifiers.contains(String(name))
        }
        storage.withLock { $0[key] = supported }
        return supported
    }
}

// MARK: - Media Query Evaluator (§9.2, Delegated to CCraneMock)

/// Evaluates CSS Media Queries Level 4/5 and VSS native platform features against
/// ``FyreClientProfile`` and optional ``FyreViewportMetrics`` via `crane_vss_resolve`.
public enum VSSMediaEvaluator {
    public static func evaluate(
        _ queryList: VSSMediaQueryList,
        profile: FyreClientProfile,
        viewport: FyreViewportMetrics?
    ) -> Bool {
        guard let rawSource = queryList.rawSource, !rawSource.isEmpty else {
            return false
        }
        let probeNode = FyreSubtreeNode(id: 1, kind: .element, tagName: "VStack")
        let probeSheet = VSSStylesheetSource(
            vss: "@media \(rawSource) { VStack { __mq_hit__(); } }",
            url: nil,
            contentType: "text/vss"
        )
        let caps = FyreDialectCapabilities(dialect: "swiftui")
        guard let result = LocalVSSEngine.runCraneVSSResolve(
            root: probeNode,
            stylesheets: [probeSheet],
            registry: [:],
            profile: profile,
            viewport: viewport,
            capabilities: caps,
            supportsCache: nil
        ) else {
            return false
        }
        return result.styleTable.contains("__mq_hit__()")
    }
}

// MARK: - Stylesheet Compilation Types

public struct VSSStylesheetSource: Sendable, Equatable {
    public let vss: String
    public let url: URL?
    public let contentType: String?

    public init(vss: String, url: URL? = nil, contentType: String? = nil) {
        self.vss = vss
        self.url = url
        self.contentType = contentType
    }
}

/// Result returned by an `@import` loader callback during compilation.
public enum VSSImportLoadResult: Sendable, Equatable {
    case loaded(vss: String, contentType: String?)
    case failed(message: String)
    case notFound
}

public struct VSSCompiledRule: Sendable, Equatable {
    public let ruleID: Int
    public let selectors: [VSSComplexSelector]
    public let customProperties: [VSSCustomPropertyDeclaration]
    public let statements: [VSSRuleStatement]
    public let layerRank: Int
    public let sourceOrder: Int
    public let mediaGuards: [VSSMediaQueryList]
    public let supportsGuards: [VSSSupportsCondition]
}

public struct VSSGuardedFontFace: Sendable, Equatable {
    public let payload: FyreFontFacePayload
    public let mediaGuards: [VSSMediaQueryList]
    public let supportsGuards: [VSSSupportsCondition]
}

/// Immutable, `Sendable` stylesheet bundle ready for repeated iterative evaluations via `CCraneMock`.
public struct VSSCompiledStylesheetSet: Sendable, Equatable {
    public let rules: [VSSCompiledRule]
    public let fontFaces: [VSSGuardedFontFace]
    public let diagnostics: [VSSDiagnostic]
    public let activeDialect: String

    let sources: [VSSStylesheetSource]
    let importRegistry: [String: VSSStylesheetSource]

    public static let empty = VSSCompiledStylesheetSet(
        rules: [],
        fontFaces: [],
        diagnostics: [],
        activeDialect: "swiftui"
    )

    public init(
        rules: [VSSCompiledRule],
        fontFaces: [VSSGuardedFontFace],
        diagnostics: [VSSDiagnostic],
        activeDialect: String = "swiftui"
    ) {
        self.rules = rules
        self.fontFaces = fontFaces
        self.diagnostics = diagnostics
        self.activeDialect = activeDialect
        self.sources = []
        self.importRegistry = [:]
    }

    init(
        rules: [VSSCompiledRule],
        fontFaces: [VSSGuardedFontFace],
        diagnostics: [VSSDiagnostic],
        activeDialect: String,
        sources: [VSSStylesheetSource],
        importRegistry: [String: VSSStylesheetSource]
    ) {
        self.rules = rules
        self.fontFaces = fontFaces
        self.diagnostics = diagnostics
        self.activeDialect = activeDialect
        self.sources = sources
        self.importRegistry = importRegistry
    }
}

// MARK: - Resolution & Interned Diff Outputs

/// Resolved VSS modifier statement list for a single DOM node.
public struct VSSResolvedNodeStyle: Sendable, Equatable {
    public let nodeID: FyreNodeID
    public let statements: [String]?

    public init(nodeID: FyreNodeID, statements: [String]?) {
        self.nodeID = nodeID
        self.statements = statements
    }
}

/// Complete result of a VSS cascade pass over a document tree.
public struct VSSResolutionResult: Sendable, Equatable {
    public let resolvedStyles: [VSSResolvedNodeStyle]
    public let activeFontFaces: [FyreFontFacePayload]
    public let diagnostics: [VSSDiagnostic]

    public var statementsByNodeID: [FyreNodeID: [String]?] {
        var map: [FyreNodeID: [String]?] = [:]
        map.reserveCapacity(resolvedStyles.count)
        for entry in resolvedStyles {
            map[entry.nodeID] = entry.statements
        }
        return map
    }
}

/// Minimal interned diff payload ready for an atomic ``RenderCommit`` (§12.1).
public struct VSSInternedStyleDiff: Sendable, Equatable {
    public let styleTable: [String]
    public let ops: [RenderOp]

    public var isEmpty: Bool { ops.isEmpty }

    public init(styleTable: [String], ops: [RenderOp]) {
        self.styleTable = styleTable
        self.ops = ops
    }
}

// MARK: - Framework-Agnostic VSS 1.0 Core Engine (Delegated to CCraneMock)

/// Iterative, framework-agnostic VSS 1.0 Core engine delegating compilation, selector matching,
/// two-phase cascade, `var()`/`attr()` substitution, `@layer`/`@import`/`@media`/`@supports`
/// evaluation, and `@font-face` extraction to `crane_vss_resolve` in `CCraneMock`.
public enum LocalVSSEngine {
    /// Checks whether a stylesheet `Content-Type` or `<link type>` / `<style type>` matches
    /// the active dialect (`text/<dialect>+vss`) or generic `text/vss` (§3.1, §3.2).
    public static func isContentTypeCompatible(
        _ rawContentType: String?,
        activeDialect: String = "swiftui"
    ) -> Bool {
        guard let rawContentType else { return true }
        let mediaType: String
        if let semi = rawContentType.firstIndex(of: ";") {
            mediaType = rawContentType[..<semi].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        } else {
            mediaType = rawContentType.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
        if mediaType.isEmpty || mediaType == "text/vss" {
            return true
        }
        let lowerDialect = activeDialect.lowercased()
        return mediaType == "text/\(lowerDialect)+vss" || mediaType == "application/\(lowerDialect)+vss"
    }

    // MARK: - Stylesheet Compilation & @import Preloading

    /// Compiles one or more ordered stylesheets via `CCraneMock`, preloading `@import` targets
    /// through `importLoader` into the Zig engine registry so Zig handles `@import` depth cap 8,
    /// cycle breaking, dialect filtering, and CSS Cascade 5 `@layer` ranks.
    public static func compile(
        sources: [VSSStylesheetSource],
        activeDialect: String = "swiftui",
        importLoader: ((URL) -> VSSImportLoadResult)? = nil
    ) -> VSSCompiledStylesheetSet {
        let dialect = activeDialect.lowercased()
        var registry: [String: VSSStylesheetSource] = [:]
        var extraDiagnostics: [VSSDiagnostic] = []

        // Preload @import targets via caller's `importLoader` closure into the wire registry.
        if let importLoader {
            var queue: [(url: URL, depth: Int)] = []
            var visited: Set<String> = []
            for src in sources {
                if let u = src.url {
                    visited.insert(u.absoluteString)
                }
                if isContentTypeCompatible(src.contentType, activeDialect: dialect) {
                    for impURL in LocalVSSParser.extractImportURLs(from: src.vss, baseURL: src.url) {
                        queue.append((impURL, 1))
                    }
                }
            }
            var head = 0
            while head < queue.count {
                let (url, depth) = queue[head]
                head += 1
                let key = url.absoluteString
                if registry[key] != nil || visited.contains(key) {
                    continue
                }
                if depth > LocalVSSLimits.maxImportDepth + 1 {
                    continue
                }
                visited.insert(key)
                switch importLoader(url) {
                case let .loaded(vss, contentType):
                    let sheet = VSSStylesheetSource(vss: vss, url: url, contentType: contentType)
                    registry[key] = sheet
                    if isContentTypeCompatible(contentType, activeDialect: dialect) {
                        for nextURL in LocalVSSParser.extractImportURLs(from: vss, baseURL: url) {
                            queue.append((nextURL, depth + 1))
                        }
                    }
                case let .failed(message):
                    extraDiagnostics.append(
                        VSSDiagnostic(
                            severity: .warning,
                            message: "Failed to load @import stylesheet '\(key)': \(message)"
                        )
                    )
                case .notFound:
                    break
                }
            }
        }

        // Collect all declared @font-face payloads via `crane_vss_parse` on compatible sources.
        var guardedFonts: [VSSGuardedFontFace] = []
        var seenFonts: Set<FyreFontFaceDescriptor> = []
        var allToScan = sources
        allToScan.append(contentsOf: registry.values)
        for src in allToScan where isContentTypeCompatible(src.contentType, activeDialect: dialect) {
            let parsed = LocalVSSParser.parse(src.vss, baseURL: src.url)
            for ff in parsed.fontFaces {
                if seenFonts.insert(ff.descriptor).inserted {
                    guardedFonts.append(VSSGuardedFontFace(payload: ff, mediaGuards: [], supportsGuards: []))
                }
            }
        }

        // Probe compile diagnostics directly via Zig `crane_vss_resolve`.
        let dummyRoot = FyreSubtreeNode(id: 1, kind: .document, children: [])
        let probeCaps = FyreDialectCapabilities(dialect: dialect)
        let probeResult = runCraneVSSResolve(
            root: dummyRoot,
            stylesheets: sources,
            registry: registry,
            profile: nil,
            viewport: nil,
            capabilities: probeCaps,
            supportsCache: nil
        )

        var diagnostics = probeResult?.diagnostics ?? []
        diagnostics.append(contentsOf: extraDiagnostics)

        return VSSCompiledStylesheetSet(
            rules: [],
            fontFaces: guardedFonts,
            diagnostics: diagnostics,
            activeDialect: dialect,
            sources: sources,
            importRegistry: registry
        )
    }

    // MARK: - Iterative Two-Phase Cascade Resolution (Delegated to CCraneMock)

    /// Resolves VSS styles iteratively across `root` via `crane_vss_resolve` in `CCraneMock`
    /// (safe on 2,000+ depth trees with zero stack overflow).
    public static func resolve(
        root: FyreSubtreeNode,
        compiled: VSSCompiledStylesheetSet,
        profile: FyreClientProfile,
        viewport: FyreViewportMetrics? = nil,
        capabilities: FyreDialectCapabilities? = nil,
        supportsCache: VSSSupportsCache = VSSSupportsCache()
    ) -> VSSResolutionResult {
        let effectiveCaps = capabilities ?? FyreDialectCapabilities(dialect: compiled.activeDialect)
        guard let wireResult = runCraneVSSResolve(
            root: root,
            stylesheets: compiled.sources,
            registry: compiled.importRegistry,
            profile: profile,
            viewport: viewport,
            capabilities: effectiveCaps,
            supportsCache: supportsCache
        ) else {
            return VSSResolutionResult(resolvedStyles: [], activeFontFaces: [], diagnostics: [])
        }

        // Walk `root` iteratively in pre-order to build `VSSResolvedNodeStyle` for every node.
        var resolvedStyles: [VSSResolvedNodeStyle] = []
        var stack: [FyreSubtreeNode] = [root]
        while let node = stack.popLast() {
            if let indices = wireResult.nodeStyleIndices[node.id] {
                var stmts: [String] = []
                stmts.reserveCapacity(indices.count)
                for idx in indices where idx >= 0 && idx < wireResult.styleTable.count {
                    stmts.append(wireResult.styleTable[idx])
                }
                resolvedStyles.append(VSSResolvedNodeStyle(nodeID: node.id, statements: stmts))
            } else {
                resolvedStyles.append(VSSResolvedNodeStyle(nodeID: node.id, statements: nil))
            }
            for child in node.children.reversed() {
                stack.append(child)
            }
        }

        // Filter out compile-time diagnostics already reported on `compiled.diagnostics`.
        var resolveDiags = wireResult.diagnostics
        if !compiled.diagnostics.isEmpty && resolveDiags.count >= compiled.diagnostics.count {
            let prefixMatches = zip(compiled.diagnostics, resolveDiags).allSatisfy { $0 == $1 }
            if prefixMatches {
                resolveDiags.removeFirst(compiled.diagnostics.count)
            }
        }

        return VSSResolutionResult(
            resolvedStyles: resolvedStyles,
            activeFontFaces: wireResult.fontFaces,
            diagnostics: resolveDiags
        )
    }

    // MARK: - Internal C ABI Bridge for `crane_vss_resolve`

    private final class ProbeTrampolineBox {
        let cache: VSSSupportsCache?
        let probe: (@Sendable (String) -> Bool)?
        let supportedModifiers: Set<String>

        init(
            cache: VSSSupportsCache?,
            probe: (@Sendable (String) -> Bool)?,
            supportedModifiers: Set<String>
        ) {
            self.cache = cache
            self.probe = probe
            self.supportedModifiers = supportedModifiers
        }
    }

    private static let cProbeCallback: crane_supports_probe_fn = { ctx, stmtBytes in
        guard let ctx else { return false }
        let box = Unmanaged<ProbeTrampolineBox>.fromOpaque(ctx).takeUnretainedValue()
        let query = craneBytesToString(stmtBytes)
        if let cache = box.cache {
            return cache.evaluateSignatureProbe(
                query,
                probe: box.probe,
                fallbackSupportedModifiers: box.supportedModifiers
            )
        }
        if let probe = box.probe {
            return probe(query)
        }
        let name = query.prefix { $0 != "(" }
        return box.supportedModifiers.contains(String(name))
    }

    static func runCraneVSSResolve(
        root: FyreSubtreeNode,
        stylesheets: [VSSStylesheetSource],
        registry: [String: VSSStylesheetSource],
        profile: FyreClientProfile?,
        viewport: FyreViewportMetrics?,
        capabilities: FyreDialectCapabilities,
        supportsCache: VSSSupportsCache?
    ) -> CraneVSSResolveResult? {
        var encoder = CraneWireEncoder(capacity: 1024)
        let prefs = FyreUserPreferences(
            colorScheme: profile?.colorScheme ?? .light,
            reducedMotion: profile?.reducedMotion ?? false,
            highContrast: profile?.contrast == .increased
        )
        encoder.writeVSSResolveRequest(
            root: root,
            stylesheets: stylesheets,
            registry: registry,
            inlineBlocks: [],
            profile: profile,
            viewport: viewport,
            preferences: prefs,
            capabilities: capabilities
        )

        var outWire = crane_owned_bytes_t()
        let status: crane_mock_status
        if capabilities.supportsModifierSignature != nil {
            let box = ProbeTrampolineBox(
                cache: supportsCache,
                probe: capabilities.supportsModifierSignature,
                supportedModifiers: capabilities.supportedModifiers
            )
            status = withExtendedLifetime(box) {
                let rawCtx = Unmanaged.passUnretained(box).toOpaque()
                return withCraneBytes(encoder.bytes) { reqBytes in
                    crane_vss_resolve(reqBytes, cProbeCallback, rawCtx, &outWire)
                }
            }
        } else {
            status = withCraneBytes(encoder.bytes) { reqBytes in
                crane_vss_resolve(reqBytes, nil, nil, &outWire)
            }
        }
        defer { crane_bytes_free(outWire) }

        guard status == CRANE_MOCK_OK else {
            return nil
        }
        var decoder = CraneWireDecoder(owned: outWire)
        return try? decoder.readVSSResolveResult()
    }

    // MARK: - Tree Attachment & Interned Diff Helpers

    /// Iteratively rebuilds `root` with `resolvedStyleStatements` attached to each node (zero recursion).
    public static func attachResolvedStyles(
        _ root: FyreSubtreeNode,
        resolvedByNodeID: [FyreNodeID: [String]?]
    ) -> FyreSubtreeNode {
        var stack: [(FyreSubtreeNode, Bool)] = [(root, false)]
        var results: [FyreSubtreeNode] = []

        while let (node, expanded) = stack.popLast() {
            if !expanded {
                stack.append((node, true))
                for child in node.children.reversed() {
                    stack.append((child, false))
                }
            } else {
                let count = node.children.count
                let rebuiltChildren: [FyreSubtreeNode]
                if count == 0 {
                    rebuiltChildren = []
                } else {
                    let start = results.count - count
                    rebuiltChildren = Array(results[start...])
                    results.removeLast(count)
                }
                let attachedStatements = resolvedByNodeID[node.id] ?? nil
                results.append(
                    FyreSubtreeNode(
                        id: node.id,
                        kind: node.kind,
                        tagName: node.tagName,
                        textValue: node.textValue,
                        attributes: node.attributes,
                        controlState: node.controlState,
                        interactionStates: node.interactionStates,
                        resolvedStyleStatements: attachedStatements,
                        children: rebuiltChildren
                    )
                )
            }
        }

        return results.last ?? root
    }

    /// Builds a minimal interned `(styleTable, ops)` diff comparing previous vs. current
    /// per-node `resolvedStyleStatements`, emitting `.setInternedStyles` ONLY for changed nodes (§12.1).
    public static func buildInternedStyleDiff(
        previous: [FyreNodeID: [String]?],
        current: [VSSResolvedNodeStyle]
    ) -> VSSInternedStyleDiff {
        var styleTable: [String] = []
        var indexByStatement: [String: Int] = [:]
        var ops: [RenderOp] = []

        for entry in current {
            let prev: [String]? = previous[entry.nodeID] ?? nil
            guard prev != entry.statements else {
                continue
            }
            if let statements = entry.statements {
                var indices: [Int] = []
                indices.reserveCapacity(statements.count)
                for stmt in statements {
                    if let existingIdx = indexByStatement[stmt] {
                        indices.append(existingIdx)
                    } else {
                        let newIdx = styleTable.count
                        styleTable.append(stmt)
                        indexByStatement[stmt] = newIdx
                        indices.append(newIdx)
                    }
                }
                ops.append(.setInternedStyles(nodeID: entry.nodeID, indices: indices))
            } else {
                ops.append(.setResolvedStyles(nodeID: entry.nodeID, statements: nil))
            }
        }

        return VSSInternedStyleDiff(styleTable: styleTable, ops: ops)
    }
}
