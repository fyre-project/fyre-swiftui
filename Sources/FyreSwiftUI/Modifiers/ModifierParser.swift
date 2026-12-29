import Foundation
import Observation
import SwiftUI

/// Parses SwiftUI modifier syntax strings into typed modifier collections using
/// O(1) lookups against a ``FyreElementRegistry``, backed by a bounded LRU cache.
@Observable
@MainActor
final class ModifierParser {
    @ObservationIgnored private let _$observationRegistrar = FyreObservationRegistrar()

    /// Default maximum number of cached modifier strings.
    nonisolated static let maxCacheEntries = 512

    /// Maximum allowed UTF-8 byte length for a single `style="..."` string.
    nonisolated static let maxInputBytes = 32_768

    /// Maximum number of modifiers extracted from a single `style="..."` string.
    nonisolated static let maxModifiersPerStyle = 128

    private let registry: FyreElementRegistry

    @ObservationIgnored
    private var cache: LRUCache

    @ObservationIgnored
    private var cachedRegistryGeneration: UInt64

    private static var defaultStaticRegistry: FyreElementRegistry?
    private static var defaultStaticParser: ModifierParser?

    init(registry: FyreElementRegistry, maxCacheEntries: Int = ModifierParser.maxCacheEntries) {
        self.registry = registry
        self.cache = LRUCache(capacity: max(1, maxCacheEntries))
        self.cachedRegistryGeneration = registry.modifierGeneration
    }

    /// Number of entries currently stored in the parser cache.
    var cacheCount: Int {
        cache.count
    }

    /// Removes all cached modifier parse results.
    func clearCache() {
        cache.removeAll()
    }

    /// Static parsing method for contexts where `@Environment(ModifierParser.self)` is unavailable.
    /// Uses a bounded static `ModifierParser` cache when `registry` is `nil` (or matches the default static registry).
    static func parseStatic(
        _ input: String,
        registry: FyreElementRegistry? = nil
    ) -> ParsedModifierCollection {
        if let registry {
            if let defaultRegistry = defaultStaticRegistry, registry === defaultRegistry,
               let parser = defaultStaticParser {
                return parser.parse(input)
            }
            return parseUncached(input, registry: registry)
        }

        if let parser = defaultStaticParser {
            return parser.parse(input)
        }
        let standard = defaultStaticRegistry ?? FyreElementRegistry.standard()
        defaultStaticRegistry = standard
        let parser = ModifierParser(registry: standard)
        defaultStaticParser = parser
        return parser.parse(input)
    }

    /// Static parsing method that resolves `attr(...)` expressions against `node` when present.
    /// Fast-paths directly through the static LRU cache when `node == nil` or `!input.contains("attr(")`.
    static func parseStatic(
        _ input: String,
        resolvingAttributesOf node: FyreNode?,
        registry: FyreElementRegistry? = nil
    ) -> ParsedModifierCollection {
        guard let node, input.contains("attr(") else {
            return parseStatic(input, registry: registry)
        }
        let activeRegistry: FyreElementRegistry
        if let registry {
            activeRegistry = registry
        } else {
            let standard = defaultStaticRegistry ?? FyreElementRegistry.standard()
            defaultStaticRegistry = standard
            activeRegistry = standard
        }
        return parseUncached(input, resolvingAttributesOf: node, registry: activeRegistry)
    }

    /// Static parsing method for pre-split VSS modifier statement arrays.
    static func parseStatic(
        statements: [String],
        resolvingAttributesOf node: FyreNode? = nil,
        registry: FyreElementRegistry? = nil
    ) -> ParsedModifierCollection {
        if let registry {
            if let defaultRegistry = defaultStaticRegistry, registry === defaultRegistry,
               let parser = defaultStaticParser {
                return parser.parse(statements: statements, resolvingAttributesOf: node)
            }
            return ModifierParser(
                registry: registry,
                maxCacheEntries: max(1, min(statements.count, Self.maxCacheEntries))
            ).parse(statements: statements, resolvingAttributesOf: node)
        }

        if let parser = defaultStaticParser {
            return parser.parse(statements: statements, resolvingAttributesOf: node)
        }
        let standard = defaultStaticRegistry ?? FyreElementRegistry.standard()
        defaultStaticRegistry = standard
        let parser = ModifierParser(registry: standard)
        defaultStaticParser = parser
        return parser.parse(statements: statements, resolvingAttributesOf: node)
    }

    /// Static convenience helper that parses `node`'s effective style, preferring
    /// `node.resolvedStyleStatements` when non-nil and falling back to `node.style`.
    static func parseStatic(
        for node: FyreNode,
        registry: FyreElementRegistry? = nil
    ) -> ParsedModifierCollection {
        if let statements = node.resolvedStyleStatements {
            return parseStatic(statements: statements, resolvingAttributesOf: node, registry: registry)
        }
        if let style = node.style, !style.isEmpty {
            return parseStatic(style, resolvingAttributesOf: node, registry: registry)
        }
        return ParsedModifierCollection(modifiers: [])
    }

    /// Parses an input modifier syntax string into a collection of modifiers,
    /// returning a cached result when available.
    func parse(_ input: String) -> ParsedModifierCollection {
        // Reject oversized inputs BEFORE touching the LRU cache so multi-megabyte
        // adversarial style strings are never retained as cache keys.
        let byteCount = input.utf8.count
        if byteCount > Self.maxInputBytes {
            return Self.makeOversizedResult(input: input, byteCount: byteCount)
        }

        if cachedRegistryGeneration != registry.modifierGeneration {
            cache.removeAll()
            cachedRegistryGeneration = registry.modifierGeneration
        }
        if let cached = cache.get(input) {
            return cached
        }
        let result = Self.parseUncached(input, registry: registry)
        cache.set(result, forKey: input)
        return result
    }

    /// Parses an input modifier syntax string into a collection of modifiers, resolving
    /// dynamic `attr(...)` expressions against `node` when present.
    ///
    /// Fast-paths directly through the LRU cache when `node == nil` or `!input.contains("attr(")`.
    func parse(
        _ input: String,
        resolvingAttributesOf node: FyreNode?
    ) -> ParsedModifierCollection {
        guard let node, input.contains("attr(") else {
            return parse(input)
        }
        return Self.parseUncached(input, resolvingAttributesOf: node, registry: registry)
    }

    /// Parses pre-split VSS modifier statements independently so each statement hits the
    /// O(1) LRU cache.
    func parse(
        statements: [String],
        resolvingAttributesOf node: FyreNode? = nil
    ) -> ParsedModifierCollection {
        guard !statements.isEmpty else {
            return ParsedModifierCollection(modifiers: [])
        }
        if statements.count == 1 {
            let only = statements[0]
            guard !only.isEmpty else {
                return ParsedModifierCollection(modifiers: [])
            }
            return parse(only, resolvingAttributesOf: node)
        }

        var combined: [ParsedModifier] = []
        combined.reserveCapacity(min(statements.count, Self.maxModifiersPerStyle))
        var combinedParseIssues: [ModifierResolutionIssue] = []
        var didTruncate = false

        for statement in statements {
            if statement.isEmpty || statement.allSatisfy({ $0.isWhitespace || $0.isNewline }) {
                continue
            }

            let subResult = parse(statement, resolvingAttributesOf: node)
            let remaining = Self.maxModifiersPerStyle - combined.count

            if remaining <= 0 {
                if !subResult.modifiers.isEmpty {
                    didTruncate = true
                    break
                }
                Self.appendBoundedIssues(subResult.parseIssues, into: &combinedParseIssues)
                continue
            }

            Self.appendBoundedIssues(subResult.parseIssues, into: &combinedParseIssues)

            combined += subResult.modifiers.prefix(remaining)
            if subResult.modifiers.count > remaining {
                didTruncate = true
                break
            }
        }

        if didTruncate {
            let preview = statements.joined(separator: "; ").excerpt(80)
            let issue = ModifierResolutionIssue(
                code: "FYRE-MOD-004",
                name: "style",
                rawSyntax: preview,
                message: "Resolved style statements exceeded maximum of \(Self.maxModifiersPerStyle) modifiers — truncated.",
                hint: "Limit total resolved modifiers on a single element to at most \(Self.maxModifiersPerStyle)."
            )
            if combinedParseIssues.count < ModifierSyntaxParser.maxParseIssues {
                combinedParseIssues.append(issue)
            } else if !combinedParseIssues.isEmpty {
                combinedParseIssues[combinedParseIssues.count - 1] = issue
            }
        }

        return ParsedModifierCollection(modifiers: combined, parseIssues: combinedParseIssues)
    }

    /// Parses the effective style of `node`, preferring engine-pre-resolved VSS statements
    /// (`node.resolvedStyleStatements`) when non-nil and falling back to raw `node.style`.
    func parse(for node: FyreNode) -> ParsedModifierCollection {
        if let statements = node.resolvedStyleStatements {
            return parse(statements: statements, resolvingAttributesOf: node)
        }
        if let style = node.style, !style.isEmpty {
            return parse(style, resolvingAttributesOf: node)
        }
        return ParsedModifierCollection(modifiers: [])
    }

    /// The calls in the style of an element that is no view, with the value of each `attr(…)`. Its type says what they do.
    func calls(for node: FyreNode) -> (calls: [ModifierCall], issues: [ModifierResolutionIssue]) {
        var calls: [ModifierCall] = [], issues: [ModifierResolutionIssue] = []
        for statement in node.resolvedStyleStatements ?? [node.style ?? ""] {
            let parsed = parse(statement), hasAttributes = statement.contains("attr(")
            Self.appendBoundedIssues(parsed.parseIssues, into: &issues)
            for call in parsed.modifiers.prefix(Self.maxModifiersPerStyle - calls.count).map(\.call) {
                calls.append(hasAttributes ? Self.substituteCall(call, keepingRawArgIndices: [], on: node, issues: &issues) : call)
            }
        }
        return (calls, issues)
    }

    private static func makeOversizedResult(input: String, byteCount: Int) -> ParsedModifierCollection {
        let issue = ModifierResolutionIssue(
            code: "FYRE-MOD-004",
            name: "style",
            rawSyntax: input.excerpt(80),
            message: "Modifier style string exceeds maximum length of \(maxInputBytes) bytes (\(byteCount) bytes) — rejected.",
            hint: "Reduce the style attribute size below \(maxInputBytes) bytes."
        )
        return ParsedModifierCollection(modifiers: [], parseIssues: [issue])
    }

    private static func parseUncached(
        _ input: String,
        registry: FyreElementRegistry
    ) -> ParsedModifierCollection {
        let signpost = FyreSignposts.beginInterval("ModifierParse")
        defer { FyreSignposts.endInterval("ModifierParse", signpost) }

        let byteCount = input.utf8.count
        if byteCount > maxInputBytes {
            return makeOversizedResult(input: input, byteCount: byteCount)
        }

        let parsed = ModifierSyntaxParser.parseChains(from: input, maxModifiers: maxModifiersPerStyle)

        var parseIssues = parsed.issues
        if parsed.wasTruncated {
            let issue = ModifierResolutionIssue(
                code: "FYRE-MOD-004",
                name: "style",
                rawSyntax: input.excerpt(80),
                message: "Modifier style string exceeded maximum of \(maxModifiersPerStyle) modifiers — truncated.",
                hint: "Limit chained modifiers in a single style attribute to at most \(maxModifiersPerStyle)."
            )
            if parseIssues.count < ModifierSyntaxParser.maxParseIssues {
                parseIssues.append(issue)
            } else if !parseIssues.isEmpty {
                parseIssues[parseIssues.count - 1] = issue
            }
        }

        let modifiers = parsed.calls.map {
            ParsedModifier($0, registry: registry)
        }
        return ParsedModifierCollection(modifiers: modifiers, parseIssues: parseIssues)
    }

    private static func parseUncached(
        _ input: String,
        resolvingAttributesOf node: FyreNode,
        registry: FyreElementRegistry
    ) -> ParsedModifierCollection {
        let signpost = FyreSignposts.beginInterval("ModifierParse")
        defer { FyreSignposts.endInterval("ModifierParse", signpost) }

        let byteCount = input.utf8.count
        if byteCount > maxInputBytes {
            return makeOversizedResult(input: input, byteCount: byteCount)
        }

        let parsed = ModifierSyntaxParser.parseChains(from: input, maxModifiers: maxModifiersPerStyle)

        var parseIssues = parsed.issues
        if parsed.wasTruncated {
            let issue = ModifierResolutionIssue(
                code: "FYRE-MOD-004",
                name: "style",
                rawSyntax: input.excerpt(80),
                message: "Modifier style string exceeded maximum of \(maxModifiersPerStyle) modifiers — truncated.",
                hint: "Limit chained modifiers in a single style attribute to at most \(maxModifiersPerStyle)."
            )
            if parseIssues.count < ModifierSyntaxParser.maxParseIssues {
                parseIssues.append(issue)
            } else if !parseIssues.isEmpty {
                parseIssues[parseIssues.count - 1] = issue
            }
        }

        var modifiers: [ParsedModifier] = []
        modifiers.reserveCapacity(parsed.calls.count)
        for call in parsed.calls {
            modifiers.append(
                resolveModifierCall(
                    call,
                    on: node,
                    registry: registry,
                    issues: &parseIssues
                )
            )
        }

        return ParsedModifierCollection(modifiers: modifiers, parseIssues: parseIssues)
    }

    private static func resolveModifierCall(
        _ call: ModifierCall,
        on node: FyreNode,
        registry: FyreElementRegistry,
        issues: inout [ModifierResolutionIssue]
    ) -> ParsedModifier {
        // As the engine does, leave `attr(…)` where the modifier reads the attribute by itself.
        let references = call.arguments.indices.filter { index in
            guard case .attr(let name, _, _) = call.arguments[index].expression, !node.isSecret(name) else { return false }
            return registry.takesAttributeName(call.arguments[index].label ?? "\(index)", of: call.name)
        }
        let resolved = substituteCall(call, keepingRawArgIndices: Set(references), on: node, issues: &issues)
        return ParsedModifier(resolved, registry: registry)
    }

    private static func appendBoundedIssues(
        _ source: [ModifierResolutionIssue],
        into destination: inout [ModifierResolutionIssue]
    ) {
        for issue in source where destination.count < ModifierSyntaxParser.maxParseIssues {
            destination.append(issue)
        }
    }

    private static func substituteCall(
        _ call: ModifierCall,
        keepingRawArgIndices: Set<Int>,
        on node: FyreNode,
        issues: inout [ModifierResolutionIssue]
    ) -> ModifierCall {
        let resolvedCallee = resolveExpr(call.callee, on: node, issues: &issues, depth: 0)
        var resolvedArgs: [ModifierArgument] = []
        resolvedArgs.reserveCapacity(call.arguments.count)
        for (index, arg) in call.arguments.enumerated() {
            if keepingRawArgIndices.contains(index) {
                resolvedArgs.append(arg)
            } else {
                resolvedArgs.append(
                    ModifierArgument(
                        label: arg.label,
                        expression: resolveExpr(arg.expression, on: node, issues: &issues, depth: 0)
                    )
                )
            }
        }
        return ModifierCall(callee: resolvedCallee, arguments: resolvedArgs, rawSource: call.rawSource)
    }

    /// The value of `expr`, with every `attr(…)` in it replaced.
    static func resolve(_ expr: ModifierExpr, on node: FyreNode) -> ModifierExpr {
        var issues: [ModifierResolutionIssue] = []
        return resolveExpr(expr, on: node, issues: &issues, depth: 0)
    }

    private static func resolveExpr(
        _ expr: ModifierExpr,
        on node: FyreNode,
        issues: inout [ModifierResolutionIssue],
        depth: Int
    ) -> ModifierExpr {
        guard depth < ModifierSyntaxParser.maxNestingDepth else {
            return expr
        }

        switch expr {
        case .attr(let name, let typeHint, let fallback):
            // Reading `node.attributes[name]` on `@MainActor` establishes `@Observable` tracking
            // so views re-render reactively when referenced attributes mutate.
            if let rawValue = node.attributes[name], !node.isSecret(name) {
                if let converted = convertAttributeValue(rawValue, of: name, typeHint: typeHint) {
                    return converted
                }
                if let fallback {
                    return resolveExpr(fallback, on: node, issues: &issues, depth: depth + 1)
                }
                if issues.count < ModifierSyntaxParser.maxParseIssues {
                    let expectedType = typeHint?.rawValue ?? "value"
                    issues.append(ModifierResolutionIssue(
                        code: "FYRE-MOD-002",
                        name: "attr",
                        rawSyntax: expr.boundedDescription(),
                        message: "Invalid value '\(rawValue)' for attribute '\(name)' on <\(node.tagName)> in \(expr.boundedDescription()) (expected <\(expectedType)>).",
                        hint: "Provide a valid <\(expectedType)> value for '\(name)' or specify a fallback in attr(\(name), <fallback>)."
                    ))
                }
                return .nil
            } else if let fallback {
                return resolveExpr(fallback, on: node, issues: &issues, depth: depth + 1)
            } else {
                if issues.count < ModifierSyntaxParser.maxParseIssues {
                    issues.append(ModifierResolutionIssue(
                        code: "FYRE-MOD-002",
                        name: "attr",
                        rawSyntax: expr.boundedDescription(),
                        message: "Attribute '\(name)' not found on <\(node.tagName)> for attr(\(name)).",
                        hint: "Set attribute '\(name)' on <\(node.tagName)> or provide a fallback in attr(\(name), <fallback>)."
                    ))
                }
                return .nil
            }

        case .member(let base, let name):
            guard let base else { return expr }
            return .member(
                base: resolveExpr(base, on: node, issues: &issues, depth: depth + 1),
                name: name
            )

        case .call(let call):
            let resolvedCallee = resolveExpr(call.callee, on: node, issues: &issues, depth: depth + 1)
            let resolvedArgs = call.arguments.map { arg in
                ModifierArgument(
                    label: arg.label,
                    expression: resolveExpr(arg.expression, on: node, issues: &issues, depth: depth + 1)
                )
            }
            return .call(ModifierCall(callee: resolvedCallee, arguments: resolvedArgs, rawSource: call.rawSource))

        case .prefix(let op, let operand):
            return .prefix(
                op: op,
                operand: resolveExpr(operand, on: node, issues: &issues, depth: depth + 1)
            )

        case .postfix(let operand, let op):
            return .postfix(
                operand: resolveExpr(operand, on: node, issues: &issues, depth: depth + 1),
                op: op
            )

        case .infix(let lhs, let op, let rhs):
            return .infix(
                lhs: resolveExpr(lhs, on: node, issues: &issues, depth: depth + 1),
                op: op,
                rhs: resolveExpr(rhs, on: node, issues: &issues, depth: depth + 1)
            )

        case .array(let elements):
            return .array(
                elements.map { resolveExpr($0, on: node, issues: &issues, depth: depth + 1) }
            )

        case .tuple(let elements):
            return .tuple(
                elements.map { arg in
                    ModifierArgument(
                        label: arg.label,
                        expression: resolveExpr(arg.expression, on: node, issues: &issues, depth: depth + 1)
                    )
                }
            )

        case .identifier, .integer, .float, .string, .interpolatedString,
             .bool, .nil, .keyPath, .slot, .cssColor, .angleDegrees:
            return expr
        }
    }

    private static func convertAttributeValue(
        _ rawValue: String,
        of name: String,
        typeHint: ModifierAttrType?
    ) -> ModifierExpr? {
        switch typeHint {
        case .string:
            return .string(rawValue)

        case .boolean:
            return FyreNode.parseBool(rawValue, for: name, isPresence: true).map(ModifierExpr.bool)

        case .integer:
            let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, let intValue = Int(trimmed) else {
                return nil
            }
            return .integer(intValue)

        case .number:
            guard let doubleValue = FyreNumberParsing.parseDouble(rawValue) else {
                return nil
            }
            return .float(doubleValue)

        case .length:
            var trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let lower = trimmed.lowercased()
            if lower.hasSuffix("pt") || lower.hasSuffix("px") {
                trimmed = String(trimmed.dropLast(2)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard let doubleValue = FyreNumberParsing.parseDouble(trimmed) else {
                return nil
            }
            return .float(doubleValue)

        case .angle:
            let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if let degrees = FyreNumberParsing.degrees(ofAngle: trimmed) {
                return .angleDegrees(degrees, raw: trimmed)
            }
            // A number without a unit is in degrees.
            return FyreNumberParsing.parseDouble(trimmed).map { .angleDegrees($0, raw: "\(trimmed)deg") }

        case .color:
            // The attribute holds a color as CSS writes it, and never one of Swift.
            let color = rawValue.word
            if color.hasPrefix("#") || color.hasSuffix(")") {
                return FyreCSSColor.parseRGBA(from: color).map { _ in .cssColor(color) }
            }
            return Color(cssName: color).map { _ in .identifier(color) }

        case .ident:
            // A word stands for the value with this name: `leading` for `.leading`.
            return rawValue.word.wholeMatch(of: /[A-Za-z_][A-Za-z0-9_]*/).map { .member(name: String($0.output)) }

        case nil:
            guard rawValue.wholeMatch(of: /[-+]?([0-9]+(\.[0-9]+)?|\.[0-9]+)([eE][-+]?[0-9]+)?|true|false/) != nil else {
                return .string(rawValue)
            }
            return ModifierSyntaxParser.parseExpression(rawValue)
        }
    }

    /// Doubly-linked O(1) LRU cache for parsed modifier collections.
    ///
    /// Uses `unowned(unsafe)` for back-pointers (`prev`) to avoid ARC weak side-table
    /// allocations. All list mutations (`insertAtFront`, `remove`, `removeAll`) clear
    /// `prev`/`next` before releasing strong ownership in `storage`.
    private final class LRUCache {
        private final class Entry {
            let key: String
            var value: ParsedModifierCollection
            unowned(unsafe) var prev: Entry?
            var next: Entry?

            init(key: String, value: ParsedModifierCollection) {
                self.key = key
                self.value = value
            }
        }

        private let capacity: Int
        private var storage: [String: Entry] = [:]
        private var head: Entry?
        private var tail: Entry?

        var count: Int { storage.count }

        init(capacity: Int) {
            self.capacity = max(1, capacity)
            self.storage.reserveCapacity(self.capacity)
        }

        deinit {
            removeAll()
        }

        func get(_ key: String) -> ParsedModifierCollection? {
            guard let entry = storage[key] else { return nil }
            moveToFront(entry)
            return entry.value
        }

        func set(_ value: ParsedModifierCollection, forKey key: String) {
            if let existing = storage[key] {
                existing.value = value
                moveToFront(existing)
                return
            }

            let entry = Entry(key: key, value: value)
            storage[key] = entry
            insertAtFront(entry)

            if storage.count > capacity, let lru = tail {
                remove(lru)
                storage.removeValue(forKey: lru.key)
            }
        }

        func removeAll() {
            var current = head
            head = nil
            tail = nil
            while let entry = current {
                current = entry.next
                entry.next = nil
                entry.prev = nil
            }
            storage.removeAll(keepingCapacity: false)
        }

        private func insertAtFront(_ entry: Entry) {
            entry.prev = nil
            entry.next = head
            head?.prev = entry
            head = entry
            if tail == nil {
                tail = entry
            }
        }

        private func remove(_ entry: Entry) {
            let prev = entry.prev
            let next = entry.next
            if let prev {
                prev.next = next
            } else {
                head = next
            }
            if let next {
                next.prev = prev
            } else {
                tail = prev
            }
            entry.prev = nil
            entry.next = nil
        }

        private func moveToFront(_ entry: Entry) {
            guard head !== entry else { return }
            remove(entry)
            insertAtFront(entry)
        }
    }
}

// MARK: - Modifier Collection (ViewModifier)

/// The values of ``FyreFastStyleLayer``.
struct FyreFastStyle {
    fileprivate(set) var opacity: Double = 1.0
    fileprivate(set) var effect = StyleEffect()
    fileprivate(set) var offset = CGSize.zero
    fileprivate(set) var blurRadius: CGFloat = 0.0
    fileprivate(set) var blurOpaque: Bool = false
    fileprivate(set) var zIndex: Double?

    /// The same as the layer, for an element without room for a scale and a rotation. SwiftUI needs less time for this than for a modifier.
    @MainActor
    func layer(on view: some View, groupZIndex: Double) -> some View {
        view
            .opacity(opacity)
            .blur(radius: blurRadius, opaque: blurOpaque)
            .offset(offset)
            .zIndex(zIndex ?? groupZIndex)
    }
}

/// Concrete, zero-`AnyView` visual modifier layer applied unconditionally on `ModifierCollection`
/// so adding, updating, or removing common visual/animation modifiers (`opacity`, `offset`, `blur`,
/// `zIndex`) preserves SwiftUI structural view identity (`@State`, `@FocusState`, scroll position,
/// and animations) without flipping `_ConditionalContent`.
///
/// A scale or a rotation takes time, also one that changes nothing. So only an element that needs it has a
/// ``StyleEffect`` here, and all others an `EmptyModifier`. An `if` would take time for each of them.
///
/// The offset is outside of the blur, because SwiftUI then needs less time for each step of a scroll.
struct FyreFastStyleLayer<Effect: ViewModifier>: ViewModifier {
    let style: FyreFastStyle
    let effect: Effect

    @Environment(\.fyreGroupZIndex) private var groupZIndex

    func body(content: Content) -> some View {
        content
            .opacity(style.opacity)
            .modifier(effect)
            .blur(radius: style.blurRadius, opaque: style.blurOpaque)
            .offset(style.offset)
            .zIndex(style.zIndex ?? groupZIndex)
    }
}

struct ModifierCollection: ViewModifier, Sendable {
    /// Shared empty collection so views can apply `.modifier(parsed?.allAsViewModifiers ?? .empty)`
    /// unconditionally without introducing extra conditional structural branches.
    nonisolated static let empty = ModifierCollection()

    /// Maximum number of concrete modifiers opened inside a single CPS existential chain
    /// before folding into one `AnyView` boundary (bounding stack depth while eliminating
    /// per-modifier `AnyView` wrapping).
    private nonisolated static let cpsChunkSize = 8

    var modifiers: [AnyRuntimeViewModifier]

    /// What the view would lose if a change of its modifiers made SwiftUI build it again.
    private var viewState: FyreViewState = []

    /// Whether the element always shows one SwiftUI view, rather than distributing its modifiers across several.
    private var isOneView = true

    /// The `zIndex` of the group around the element, for one that has none itself. Without this, the view reads it from the environment,
    /// which takes longer.
    private var groupZIndex: Double?

    /// Whether the view has room for a scale and a rotation, also while it has none.
    var hasEffect: Bool { !viewState.isEmpty && (isOneView || viewState.contains(.motion)) }

    /// The style of an element without a ``FyreViewState``, in two parts: what SwiftUI builds again when it changes, and the values of the layer around that.
    struct Parts {
        fileprivate let modifiers: ArraySlice<AnyRuntimeViewModifier>
        let layer: FyreFastStyle

        /// Whether the layer is all.
        var isOnlyLayer: Bool { modifiers.isEmpty }

        /// `view` with all that is not in the layer.
        @MainActor
        func applied(to view: some View) -> AnyView { ModifierCollection.applyDynamic(modifiers, to: view) }
    }

    /// `nil` if the view has room for what comes later, see ``SlottedModifiers``.
    var parts: Parts? {
        guard viewState.isEmpty else { return nil }
        let (dynamic, fast) = Self.decompose(modifiers, hasEffect: false)
        return Parts(modifiers: dynamic, layer: fast)
    }

    /// Whether something in it can ask for its element or for the page. When that changes, SwiftUI builds the view again anyway.
    var needsEnvironment: Bool { !viewState.isEmpty || !Self.decompose(modifiers, hasEffect: false).dynamic.isEmpty }

    nonisolated init(modifiers: [AnyRuntimeViewModifier] = []) {
        self.modifiers = modifiers
        // So that ``FyreFastStyleLayer`` can take both. This draws the same, unless the blur is opaque.
        for index in modifiers.indices.dropLast() where Self.fastRank(for: modifiers[index].modifier) == Self.offsetRank {
            if case .blur(_, opaque: false) = modifiers[index + 1].modifier as? BlurModifier {
                self.modifiers.swapAt(index, index + 1)
            }
        }
    }

    /// The same modifiers, applied so that a view with a state keeps it when they change. This costs time.
    func keeping(_ viewState: FyreViewState) -> ModifierCollection {
        var collection = self
        collection.viewState = viewState
        return collection
    }

    /// The same modifiers for the view of `node`, which also gets room for a scale and a rotation if it needs that.
    @MainActor
    func on(_ node: FyreNode, groupZIndex: Double? = nil, isOneView: Bool = true) -> ModifierCollection {
        let needsEffect = node.canGetEffect || modifiers.contains { StyleEffect.takes($0.modifier) }
        let motion: FyreViewState = needsEffect && node.depth.allowsKeepingState ? .motion : []
        var collection = keeping(node.stateToKeep.union(motion))
        collection.isOneView = isOneView
        collection.groupZIndex = groupZIndex
        return collection
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        let (dynamic, fast) = Self.decompose(modifiers, hasEffect: hasEffect)
        // Almost every element takes the last branch, for which SwiftUI needs the least time.
        if !viewState.isEmpty {
            // A style that has a scale already mostly stays as it is. Room for more would take an eighth more time.
            let isScaled = viewState == .motion && modifiers.contains { StyleEffect.takes($0.modifier) }
            let room: SlottedModifiers.Room = isScaled ? .none : .all
            if isOneView {
                content.modifier(SlottedModifiers(modifiers: dynamic, viewState: viewState, room: room, last: fast))
            } else {
                content.modifier(SlottedGroupModifiers(modifiers: dynamic, viewState: viewState, room: room, last: fast))
            }
        } else if !dynamic.isEmpty {
            Self.applyDynamic(dynamic, to: content)
                .modifier(FyreFastStyleLayer(style: fast, effect: EmptyModifier()))
        } else if let groupZIndex {
            fast.layer(on: content, groupZIndex: groupZIndex)
        } else {
            content.modifier(FyreFastStyleLayer(style: fast, effect: EmptyModifier()))
        }
    }

    /// Where the last modifiers draw a view that has its place at `frame`.
    func drawnFrame(of frame: CGRect) -> CGRect {
        let fast = Self.decompose(modifiers, hasEffect: true).fast
        let effect = fast.effect.effectValue(size: frame.size)
        return CGRect(origin: .zero, size: frame.size)
            .applying(CGAffineTransform(
                a: effect.m11, b: effect.m12, c: effect.m21, d: effect.m22, tx: effect.m31, ty: effect.m32
            ))
            .offsetBy(dx: frame.minX + fast.offset.width, dy: frame.minY + fast.offset.height)
    }

    /// Splits `modifiers` into an order-exact dynamic prefix and a trailing concrete
    /// ``FyreFastStyleLayer`` so common visual diffs never allocate `AnyView` or reset
    /// SwiftUI view identity. `hasEffect` says whether that has room for a scale and a rotation.
    private static func decompose(
        _ modifiers: [AnyRuntimeViewModifier],
        hasEffect: Bool
    ) -> (dynamic: ArraySlice<AnyRuntimeViewModifier>, fast: FyreFastStyle) {
        var fast = FyreFastStyle()
        guard !modifiers.isEmpty else {
            return (modifiers[0..<0], fast)
        }

        // Scan backward collecting trailing fast-layer modifiers whose canonical rank
        // is strictly decreasing as we move right-to-left (i.e. strictly increasing left-to-right),
        // guaranteeing 100% identical SwiftUI application order.
        var nextAllowedMaxRank = Int.max
        var splitIndex = modifiers.count
        while splitIndex > 0, let rank = fastRank(for: modifiers[splitIndex - 1].modifier), rank < nextAllowedMaxRank,
              hasEffect || !StyleEffect.takes(modifiers[splitIndex - 1].modifier) {
            nextAllowedMaxRank = rank
            splitIndex -= 1
        }
        for entry in modifiers[splitIndex...] {
            applyToFastLayer(entry.modifier, into: &fast)
        }

        return (modifiers[0..<splitIndex], fast)
    }

    private nonisolated static let offsetRank = 4

    private nonisolated static func fastRank(for modifier: any ViewModifier) -> Int? {
        if modifier is OpacityModifier { return 0 }
        if let scale = modifier as? ScaleEffectModifier { return scale.isInDepth ? nil : 1 }
        if modifier is RotationEffectModifier { return 2 }
        if modifier is BlurModifier { return 3 }
        if let offset = modifier as? OffsetModifier {
            #if os(visionOS)
            if case .offset3D = offset { return nil }
            #endif
            return offsetRank
        }
        if modifier is ZIndexModifier { return 5 }
        return nil
    }

    private static func applyToFastLayer(_ modifier: any ViewModifier, into layer: inout FyreFastStyle) {
        if let opacityMod = modifier as? OpacityModifier, case .opacity(let value) = opacityMod {
            layer.opacity = value
        } else if StyleEffect.takes(modifier) {
            _ = layer.effect.take(modifier)
        } else if let offsetMod = modifier as? OffsetModifier {
            switch offsetMod {
            case .offsetWithCoreFoundationCGSize(let size):
                layer.offset = size
            case .offsetWithCoreFoundationCGFloatCoreFoundationCGFloat(let x, let y):
                layer.offset = CGSize(width: x, height: y)
            #if os(visionOS)
            case .offset3D:
                break
            #endif
            }
        } else if let blurMod = modifier as? BlurModifier, case .blur(let radius, let opaque) = blurMod {
            layer.blurRadius = radius
            layer.blurOpaque = opaque
        } else if let zMod = modifier as? ZIndexModifier, case .zIndex(let value) = zMod {
            layer.zIndex = value
        }
    }

    @MainActor
    private static func applyDynamic(
        _ slice: ArraySlice<AnyRuntimeViewModifier>,
        to content: some View
    ) -> AnyView {
        var cursor = slice.startIndex
        let end = slice.endIndex
        let firstEnd = min(cursor + cpsChunkSize, end)
        var current = applyCPSChunk(slice, index: cursor, endIndex: firstEnd, to: content)
        cursor = firstEnd
        while cursor < end {
            let nextEnd = min(cursor + cpsChunkSize, end)
            current = applyCPSChunk(slice, index: cursor, endIndex: nextEnd, to: current)
            cursor = nextEnd
        }
        return current
    }

    /// Opens up to `cpsChunkSize` existential modifiers via Continuation-Passing Style so
    /// the entire chunk composes as concrete `ModifiedContent` types inside ONE single `AnyView`
    /// rather than wrapping every modifier in its own `AnyView`.
    @MainActor
    fileprivate static func applyCPSChunk<V: View>(
        _ slice: ArraySlice<AnyRuntimeViewModifier>,
        index: Int,
        endIndex: Int,
        to view: V
    ) -> AnyView {
        guard index < endIndex else {
            return AnyView(view)
        }
        return slice[index].applyChained(to: view, slice: slice, nextIndex: index + 1, endIndex: endIndex)
    }
}

// MARK: - AnyRuntimeViewModifier

struct AnyRuntimeViewModifier: ViewModifier, @unchecked Sendable {
    // The struct is `Sendable` as a whole, so any thread may read it.
    nonisolated(unsafe) let modifier: any ViewModifier

    init(_ modifier: any ViewModifier) {
        self.modifier = modifier
    }

    func body(content: Content) -> some View {
        apply(to: content)
    }

    /// Opens the existential `ViewModifier` once and applies it directly
    /// with a single `AnyView` erasure (no redundant outer `ViewModifier` wrapping).
    @MainActor
    func apply<V: View>(to view: V) -> AnyView {
        func open<M: ViewModifier>(_ concrete: M) -> AnyView {
            AnyView(view.modifier(concrete))
        }
        return open(modifier)
    }

    /// Opens the existential `ViewModifier` and forwards the concrete `ModifiedContent`
    /// directly into the next modifier in the chunk before erasing once at chunk end.
    @MainActor
    func applyChained<V: View>(
        to view: V,
        slice: ArraySlice<AnyRuntimeViewModifier>,
        nextIndex: Int,
        endIndex: Int
    ) -> AnyView {
        func open<M: ViewModifier>(_ concrete: M) -> AnyView {
            ModifierCollection.applyCPSChunk(slice, index: nextIndex, endIndex: endIndex, to: view.modifier(concrete))
        }
        return open(modifier)
    }
}

// MARK: - Parsed Modifier

/// Describes why a modifier call in `style="..."` could not be resolved.
struct ModifierResolutionIssue: Error, Equatable {
    /// Maximum length preserved for `rawSyntax` snippets in diagnostics and cached entries.
    static let maxRawSyntaxLength = 160

    let code: String
    let name: String
    let rawSyntax: String
    let message: String
    let hint: String

    init(
        code: String,
        name: String,
        rawSyntax: String,
        message: String,
        hint: String
    ) {
        self.code = code
        self.name = name
        self.rawSyntax = Self.truncateRawSyntax(rawSyntax)
        self.message = message
        self.hint = hint
    }

    static func wrongArguments(of name: String, in rawSyntax: String, _ error: (any Error)?) -> Self {
        let reason = error?.localizedDescription ?? "arguments did not match any supported overload"
        return Self(
            code: "FYRE-MOD-002",
            name: name,
            rawSyntax: rawSyntax,
            message: "Invalid arguments for modifier '\(rawSyntax)': \(reason) — skipped.",
            hint: "Check the SwiftUI parameter labels and value types for '.\(name)(...)'."
        )
    }

    static func unknownModifier(_ name: String, in rawSyntax: String) -> Self {
        Self(
            code: "FYRE-MOD-001",
            name: name,
            rawSyntax: rawSyntax,
            message: "Unsupported or unknown modifier '\(rawSyntax)' — skipped.",
            hint: "Verify spelling, check whether '.\(name)' is available on this OS/platform, or register a custom modifier on FyreElementRegistry."
        )
    }

    internal static func truncateRawSyntax(_ text: String, maxCharacters: Int = maxRawSyntaxLength) -> String {
        guard maxCharacters > 0 else { return "" }
        let text = text.withoutCredentials
        guard text.count > maxCharacters else { return text }
        if maxCharacters <= 3 {
            return String(text.prefix(maxCharacters))
        }
        return String(text.prefix(maxCharacters - 3)) + "..."
    }
}

/// A single parsed modifier with all possible context-specific representations.
/// Each view type tries its context-specific version first, then falls back
/// to the generic view modifier.
struct ParsedModifier: @unchecked Sendable {
    let call: ModifierCall
    let name: String
    let rawSyntax: String
    let textModifier: AnyRuntimeTextModifier?
    let imageModifier: AnyRuntimeImageModifier?
    let shapeModifier: AnyRuntimeShapeModifier?
    let viewModifier: AnyRuntimeViewModifier?
    let issue: ModifierResolutionIssue?

    /// SwiftUI modifiers that receive an address the system gives the app, or choose the window that gets it.
    private static let appOnlyModifiers: Set<String> = [
        "handlesExternalEvents", "onContinueUserActivity", "onOpenURL",
    ]

    var didResolve: Bool {
        textModifier != nil || imageModifier != nil || shapeModifier != nil || viewModifier != nil
    }

    @MainActor
    init(_ node: ModifierCall, registry: FyreElementRegistry) {
        let modifierName = node.name
        self.call = node
        self.name = modifierName
        let rawCallText: String
        if let rawSource = node.rawSource, !rawSource.isEmpty {
            rawCallText = rawSource
        } else {
            rawCallText = node.boundedDescription(maxCharacters: ModifierResolutionIssue.maxRawSyntaxLength)
        }
        let callSnippet = ModifierResolutionIssue.truncateRawSyntax(rawCallText)
        self.rawSyntax = callSnippet

        let textResult = registry.resolveTextModifierWithDiagnostic(named: modifierName, syntax: node)
        let imageResult = registry.resolveImageModifierWithDiagnostic(named: modifierName, syntax: node)
        let shapeResult = registry.resolveShapeModifierWithDiagnostic(named: modifierName, syntax: node)
        let viewResult = registry.resolveViewModifierWithDiagnostic(named: modifierName, syntax: node)

        self.textModifier = textResult.modifier
        self.imageModifier = imageResult.modifier
        self.shapeModifier = shapeResult.modifier
        self.viewModifier = viewResult.modifier

        if textResult.modifier == nil
            && imageResult.modifier == nil
            && shapeResult.modifier == nil
            && viewResult.modifier == nil
            && !modifierName.isEmpty
        {
            let resolvedIssue: ModifierResolutionIssue
            if registry.hasAnyModifier(named: modifierName) {
                let underlyingError = viewResult.lastError
                    ?? textResult.lastError
                    ?? imageResult.lastError
                    ?? shapeResult.lastError
                resolvedIssue = .wrongArguments(of: modifierName, in: callSnippet, underlyingError)
            } else if Self.appOnlyModifiers.contains(modifierName) {
                resolvedIssue = ModifierResolutionIssue(
                    code: "FYRE-MOD-001",
                    name: modifierName,
                    rawSyntax: callSnippet,
                    message: "Modifier '\(callSnippet)' is not available to a page, because only the app handles addresses from the system — skipped.",
                    hint: "Such an address can hold a login code. The app decides with FyreDeepLinkConfiguration which ones open a page."
                )
            } else if let element = registry.contentElements(withModifier: modifierName).first {
                resolvedIssue = ModifierResolutionIssue(
                    code: "FYRE-MOD-003",
                    name: modifierName,
                    rawSyntax: callSnippet,
                    message: "Modifier '\(callSnippet)' only works on elements that are no views, such as <\(element)> — skipped.",
                    hint: "Move it to the style of such an element."
                )
            } else {
                resolvedIssue = .unknownModifier(modifierName, in: callSnippet)
            }
            self.issue = resolvedIssue
        } else {
            self.issue = nil
        }
    }
}

// MARK: - Parsed Modifier Collection

/// Collection of parsed modifiers.
///
/// A text, an image or a shape first applies the modifiers that belong to its type, wherever
/// they are written, and then all others (VSS 11). Each group keeps its order.
struct ParsedModifierCollection: @unchecked Sendable {
    let modifiers: [ParsedModifier]
    internal let parseIssues: [ModifierResolutionIssue]
    /// Like ``allAsViewModifiers``, but without a warning about the modifiers that are not for every view.
    let viewModifiers: ModifierCollection

    /// Stored O(1) indicator for whether any modifier or chain-level parse issue was recorded.
    let hasIssues: Bool

    /// `FYRE-MOD-003` issues for modifiers that only support context-specific elements
    /// (`Text`, `Image`, or `Shape`) and are skipped when applied to a generic `View`.
    let viewContextDropIssues: [ModifierResolutionIssue]

    init(
        modifiers: [ParsedModifier],
        parseIssues: [ModifierResolutionIssue] = []
    ) {
        self.modifiers = modifiers
        self.parseIssues = parseIssues

        var viewMods: [AnyRuntimeViewModifier] = []
        viewMods.reserveCapacity(modifiers.count)
        var dropIssues: [ModifierResolutionIssue] = []
        var anyModifierIssue = false

        for modifier in modifiers {
            if let viewMod = modifier.viewModifier {
                viewMods.append(viewMod)
            } else if modifier.issue != nil {
                anyModifierIssue = true
            } else if dropIssues.count < ModifierSyntaxParser.maxParseIssues {
                var contexts: [String] = []
                if modifier.textModifier != nil { contexts.append("Text") }
                if modifier.imageModifier != nil { contexts.append("Image") }
                if modifier.shapeModifier != nil { contexts.append("Shape") }
                let contextDesc = contexts.isEmpty ? "context-specific elements" : contexts.joined(separator: "/")
                dropIssues.append(ModifierResolutionIssue(
                    code: "FYRE-MOD-003",
                    name: modifier.name,
                    rawSyntax: modifier.rawSyntax,
                    message: "Modifier '\(modifier.rawSyntax)' is only supported on \(contextDesc) and cannot be applied to a generic View — skipped.",
                    hint: "Use '.\(modifier.name)(...)' on a compatible element type (\(contextDesc))."
                ))
            }
        }

        self.viewModifiers = ModifierCollection(modifiers: viewMods)
        self.viewContextDropIssues = dropIssues
        self.hasIssues = !parseIssues.isEmpty || anyModifierIssue
    }

    /// Structured resolution issues for modifiers that were unknown, invalid, or rejected at parse time.
    var issues: [ModifierResolutionIssue] {
        guard hasIssues else { return [] }
        if parseIssues.isEmpty {
            return modifiers.compactMap(\.issue)
        }
        return parseIssues + modifiers.compactMap(\.issue)
    }

    /// Names of parsed modifiers that failed to resolve in any modifier domain.
    var unresolvedModifierNames: [String] {
        issues.map(\.name)
    }

    /// All modifiers that have `RuntimeViewModifier` conformance, precomputed once at parse time.
    /// Used for generic views where all modifiers are applied as `ViewModifier`s.
    ///
    /// Emits deduplicated `FYRE-MOD-003` diagnostics if any context-only (`Text`/`Image`/`Shape`)
    /// modifier was dropped in generic `View` context.
    @MainActor
    var allAsViewModifiers: ModifierCollection {
        if !viewContextDropIssues.isEmpty {
            for issue in viewContextDropIssues {
                FyreDiagnostics.emit(
                    code: FyreDiagnosticCode(rawValue: issue.code) ?? .mod002,
                    message: issue.message,
                    hint: issue.hint,
                    dedupeKey: "mod-view-compat:\(issue.rawSyntax)",
                    deferSessionRecord: true
                )
            }
        }
        return viewModifiers
    }

    // MARK: - Text Application

    /// Applies the modifiers that belong to a text, and returns all others as `ViewModifier`s.
    @MainActor
    func applyToText(
        _ text: SwiftUI.Text,
        fonts: FyrePageFonts? = nil
    ) -> (text: SwiftUI.Text, viewModifiers: ModifierCollection) {
        let applied = applyToTextWithVariant(text, fonts: fonts)
        return (applied.text, applied.viewModifiers)
    }

    @MainActor
    func applyToTextWithVariant(
        _ text: SwiftUI.Text,
        fonts: FyrePageFonts? = nil
    ) -> (text: SwiftUI.Text, viewModifiers: ModifierCollection, usesSizeDependentVariant: Bool) {
        var result = text
        var remainingViewModifiers: [AnyRuntimeViewModifier] = []
        var usesSizeDependentVariant = false

        for modifier in modifiers {
            if let textMod = modifier.textModifier, textMod.supportsDirectTextApplication {
                result = textMod.textBody(content: result, fonts: fonts)
                if let variant = textMod.usesSizeDependentVariant {
                    usesSizeDependentVariant = variant
                }
            } else if let viewMod = modifier.viewModifier {
                remainingViewModifiers.append(viewMod)
            } else if modifier.issue == nil {
                FyreDiagnostics.emit(
                    code: .mod003,
                    message: "Modifier '\(modifier.rawSyntax)' is not supported on <Text> — skipped.",
                    hint: "This modifier applies only to another element type (such as Image or Shape).",
                    dedupeKey: "mod-text-compat:\(modifier.rawSyntax)",
                    deferSessionRecord: true
                )
            }
        }

        return (result, ModifierCollection(modifiers: remainingViewModifiers), usesSizeDependentVariant)
    }

    // MARK: - Image Application

    /// Splits the modifiers into those that belong to an image and all others.
    @MainActor
    internal func splitImageAndViewModifiers(
        node: FyreNode? = nil,
        session: FyreTabSession? = nil,
        elementName: String = "<Image>"
    ) -> (imageModifiers: [AnyRuntimeImageModifier], viewModifiers: ModifierCollection) {
        var imageMods: [AnyRuntimeImageModifier] = []
        var remainingViewModifiers: [AnyRuntimeViewModifier] = []
        let nodePrefix = node.map { "\($0.id):" } ?? ""

        for modifier in modifiers {
            if let imageMod = modifier.imageModifier {
                imageMods.append(imageMod)
            } else if let viewMod = modifier.viewModifier {
                remainingViewModifiers.append(viewMod)
            } else if modifier.issue == nil {
                FyreDiagnostics.emit(
                    code: .mod003,
                    message: "Modifier '\(modifier.rawSyntax)' is not supported on \(elementName) — skipped.",
                    hint: "This modifier applies only to another element type (such as Text or Shape).",
                    node: node,
                    session: session,
                    dedupeKey: "mod-image-compat:\(nodePrefix)\(modifier.rawSyntax)",
                    deferSessionRecord: true
                )
            }
        }
        return (imageMods, ModifierCollection(modifiers: remainingViewModifiers))
    }

    /// Applies the modifiers that belong to an image, and returns all others as `ViewModifier`s.
    @MainActor
    func applyToImage(_ image: SwiftUI.Image) -> (image: SwiftUI.Image, viewModifiers: ModifierCollection) {
        let split = splitImageAndViewModifiers()
        let result = split.imageModifiers.reduce(image) { current, imageMod in
            imageMod.imageBody(content: current)
        }
        return (result, split.viewModifiers)
    }

    // MARK: - Shape Application

    /// Applies the modifiers that belong to the shape of `node`, and then all others.
    ///
    /// The first `fill` or `stroke` turns the shape into a view, which has no `trim` any more.
    @MainActor
    func applyToShape<S: SwiftUI.Shape>(_ shape: S, of node: FyreNode? = nil) -> AnyView {
        var currentShape: any SwiftUI.Shape = shape
        var resultView: AnyView?
        var viewModifiers: [AnyRuntimeViewModifier] = []

        for modifier in modifiers {
            if let viewMod = modifier.viewModifier, resultView != nil || !viewModifiers.isEmpty || modifier.shapeModifier == nil {
                // Every view has `offset`, too. So for a shape it only comes first if it is written there.
                viewModifiers.append(viewMod)
            } else if let shapeMod = modifier.shapeModifier, resultView == nil {
                switch shapeMod.shapeBody(content: currentShape) {
                case .shape(let newShape):
                    currentShape = newShape
                case .view(let view):
                    resultView = view
                }
            } else if modifier.shapeModifier != nil {
                FyreDiagnostics.emit(
                    code: .mod003,
                    message: "Shape modifier '\(modifier.rawSyntax)' cannot be applied after .fill or .stroke — skipped.",
                    hint: "Move '.\(modifier.name)(...)' before .fill(), .stroke() and .strokeBorder().",
                    dedupeKey: "mod-shape-order:\(modifier.rawSyntax)",
                    deferSessionRecord: true
                )
            } else if modifier.issue == nil {
                FyreDiagnostics.emit(
                    code: .mod003,
                    message: "Modifier '\(modifier.rawSyntax)' is not supported on Shape elements — skipped.",
                    hint: "This modifier applies only to another element type (such as Text or Image).",
                    dedupeKey: "mod-shape-compat:\(modifier.rawSyntax)",
                    deferSessionRecord: true
                )
            }
        }

        let baseView = resultView ?? AnyView(currentShape)
        if viewModifiers.isEmpty, node?.canGetEffect != true {
            return baseView
        }
        let collection = ModifierCollection(modifiers: viewModifiers)
        return AnyView(baseView.modifier(node.map { collection.on($0) } ?? collection))
    }
}
