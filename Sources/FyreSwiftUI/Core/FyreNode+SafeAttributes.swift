import CoreGraphics
import Foundation

/// Central validated attribute extractors on ``FyreNode``.
///
/// Mirrors browser WebIDL/CSS coercion: invalid, `NaN`, non-finite, C99 hex-float,
/// or inverted numeric/range values are rejected or clamped once at the read boundary so
/// individual views and add-ons never trap on malformed markup attributes.
extension FyreNode {
    // MARK: - True and False

    /// Reads an attribute that only has to be there, such as `disabled`.
    ///
    /// `""`, `"true"`, `"1"` and the name of the attribute are true. Without the attribute, it is false.
    public func presenceBool(for name: String, session: FyreTabSession? = nil) -> Bool {
        bool(for: name, isPresence: true, session: session) ?? false
    }

    /// Reads an attribute that has to say `"true"`, `"1"`, `"false"` or `"0"`, such as `isOn`.
    ///
    /// Returns `nil` if it is missing or says something else. Then the default of SwiftUI counts.
    public func explicitBool(for name: String, session: FyreTabSession? = nil) -> Bool? {
        bool(for: name, isPresence: false, session: session)
    }

    /// The value of a boolean attribute (VML 3.4), or `nil` if it is not a known one.
    nonisolated static func parseBool(_ raw: String, for name: String, isPresence: Bool) -> Bool? {
        switch raw {
        case "true", "1": true
        case "false", "0": false
        case "", name: isPresence ? true : nil
        default: nil
        }
    }

    func bool(for name: String, isPresence: Bool, session: FyreTabSession? = nil) -> Bool? {
        guard let raw = attributeValue(for: name) else { return nil }
        if let value = Self.parseBool(raw, for: name, isPresence: isPresence) { return value }
        let allowed = isPresence
            ? "\"\", \"true\", \"1\", \"\(name)\", \"false\" or \"0\""
            : "\"true\", \"1\", \"false\" or \"0\""
        FyreDiagnostics.emit(
            severity: .warning,
            category: .attribute,
            code: "FYRE-ATTR-001",
            message: "Ignored \(name)=\"\(raw)\" (expected \(allowed)).",
            hint: "Write \(name)=\"true\" or \(name)=\"false\".",
            node: self,
            session: session,
            dedupeKey: "attr-bool:\(id):\(name):\(raw)",
            deferSessionRecord: true
        )
        return nil
    }

    // MARK: - Numbers

    /// Parses a finite decimal `Double` attribute (rejecting `NaN`, `+infinity`,
    /// `-infinity`, and C99 hexadecimal floating-point literals).
    public func finiteDouble(for name: String, session: FyreTabSession? = nil) -> Double? {
        guard let raw = attributeValue(for: name)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty
        else {
            return nil
        }
        guard !raw.contains("x"), !raw.contains("X"),
              let parsed = Double(raw),
              parsed.isFinite
        else {
            FyreDiagnostics.emit(
                severity: .warning,
                category: .attribute,
                code: "FYRE-ATTR-001",
                message: "Ignored invalid numeric attribute \(name)=\"\(raw)\" (expected a finite decimal number).",
                hint: "Provide a finite decimal number for '\(name)' instead of '\(raw)'.",
                node: self,
                session: session,
                dedupeKey: "attr-num:\(id):\(name):\(raw)",
                deferSessionRecord: true
            )
            return nil
        }
        return parsed
    }

    /// Parses a finite `CGFloat` attribute.
    public func finiteCGFloat(for name: String, session: FyreTabSession? = nil) -> CGFloat? {
        finiteDouble(for: name, session: session).map(CGFloat.init(limiting:))
    }

    /// Parses a finite non-negative `CGFloat` attribute (`>= 0`).
    public func nonNegativeCGFloat(for name: String, session: FyreTabSession? = nil) -> CGFloat? {
        guard let value = finiteDouble(for: name, session: session) else {
            return nil
        }
        guard value >= 0 else {
            FyreDiagnostics.emit(
                severity: .warning,
                category: .attribute,
                code: "FYRE-ATTR-001",
                message: "Ignored negative attribute \(name)=\"\(value)\" (must be >= 0).",
                hint: "Provide a non-negative value (>= 0) for '\(name)'.",
                node: self,
                session: session,
                dedupeKey: "attr-nonneg:\(id):\(name):\(value)",
                deferSessionRecord: true
            )
            return nil
        }
        return value == 0 ? 0 : CGFloat(limiting: value)
    }

    /// Parses a finite positive `Double` attribute (`> 0`).
    public func positiveDouble(for name: String, session: FyreTabSession? = nil) -> Double? {
        guard let value = finiteDouble(for: name, session: session) else {
            return nil
        }
        guard value > 0 else {
            FyreDiagnostics.emit(
                severity: .warning,
                category: .attribute,
                code: "FYRE-ATTR-001",
                message: "Ignored non-positive attribute \(name)=\"\(value)\" (must be > 0).",
                hint: "Provide a positive value (> 0) for '\(name)'.",
                node: self,
                session: session,
                dedupeKey: "attr-pos:\(id):\(name):\(value)",
                deferSessionRecord: true
            )
            return nil
        }
        return value
    }

    /// Parses a finite positive `CGFloat` attribute (`> 0` after `CGFloat` conversion,
    /// protecting against 32-bit underflow to `0`).
    public func positiveCGFloat(for name: String, session: FyreTabSession? = nil) -> CGFloat? {
        guard let value = positiveDouble(for: name, session: session) else {
            return nil
        }
        let cgValue = CGFloat(limiting: value)
        guard cgValue > 0 else {
            FyreDiagnostics.emit(
                severity: .warning,
                category: .attribute,
                code: "FYRE-ATTR-001",
                message: "Ignored out-of-range positive CGFloat attribute \(name)=\"\(value)\".",
                hint: "Provide a positive value representable as a finite positive CGFloat for '\(name)'.",
                node: self,
                session: session,
                dedupeKey: "attr-pos-cgfloat:\(id):\(name):\(value)",
                deferSessionRecord: true
            )
            return nil
        }
        return cgValue
    }

    /// Parses a finite `Double` attribute clamped into `range`.
    public func clampedDouble(
        for name: String,
        in range: ClosedRange<Double>,
        session: FyreTabSession? = nil
    ) -> Double? {
        guard let value = finiteDouble(for: name, session: session) else {
            return nil
        }
        return min(max(value, range.lowerBound), range.upperBound)
    }

    /// Parses an ordered, finite, non-degenerate `ClosedRange<Double>` from minimum/maximum attributes.
    ///
    /// Guarantees `lower < upper` with a finite span:
    /// - Normalizes explicitly inverted `min > max` inputs with a `FYRE-ATTR-001` warning.
    /// - Avoids inverting omitted bounds against defaults (e.g. `min="10"` without `max` expands upper bound).
    /// - Expands degenerate zero-width `x...x` ranges (or falls back to defaults when expansion cannot advance).
    public func safeClosedRange(
        minAttribute: String,
        maxAttribute: String,
        fallbackMinAttribute: String? = nil,
        fallbackMaxAttribute: String? = nil,
        defaultMin: Double = 0,
        defaultMax: Double = 1,
        session: FyreTabSession? = nil
    ) -> ClosedRange<Double> {
        let safeDefaultLower: Double
        let safeDefaultUpper: Double
        if defaultMin.isFinite && defaultMax.isFinite {
            let low = min(defaultMin, defaultMax)
            let high = max(defaultMin, defaultMax)
            if low < high && (high - low).isFinite {
                safeDefaultLower = low == 0 ? 0.0 : low
                safeDefaultUpper = high == 0 ? 0.0 : high
            } else if low == high, (low + 1.0) > low, ((low + 1.0) - low).isFinite {
                safeDefaultLower = low == 0 ? 0.0 : low
                safeDefaultUpper = low + 1.0
            } else {
                safeDefaultLower = 0.0
                safeDefaultUpper = 1.0
            }
        } else {
            safeDefaultLower = 0.0
            safeDefaultUpper = 1.0
        }

        let defaultSpan = max(1.0, safeDefaultUpper - safeDefaultLower)

        let explicitMin = finiteDouble(for: minAttribute, session: session)
            ?? fallbackMinAttribute.flatMap { finiteDouble(for: $0, session: session) }
        let explicitMax = finiteDouble(for: maxAttribute, session: session)
            ?? fallbackMaxAttribute.flatMap { finiteDouble(for: $0, session: session) }

        var lower: Double
        var upper: Double

        switch (explicitMin, explicitMax) {
        case (let minVal?, let maxVal?):
            if minVal > maxVal {
                FyreDiagnostics.emit(
                    severity: .warning,
                    category: .attribute,
                    code: "FYRE-ATTR-001",
                    message: "Normalized inverted range \(minAttribute)=\(minVal) > \(maxAttribute)=\(maxVal) to \(maxVal)...\(minVal).",
                    hint: "Ensure '\(minAttribute)' is less than '\(maxAttribute)'.",
                    node: self,
                    session: session,
                    dedupeKey: "attr-range-inv:\(id):\(minAttribute):\(minVal):\(maxVal)",
                    deferSessionRecord: true
                )
                lower = maxVal
                upper = minVal
            } else {
                lower = minVal
                upper = maxVal
            }

        case (let minVal?, nil):
            lower = minVal
            if minVal < safeDefaultUpper {
                upper = safeDefaultUpper
            } else {
                let expandedUpper = minVal + defaultSpan
                FyreDiagnostics.emit(
                    severity: .warning,
                    category: .attribute,
                    code: "FYRE-ATTR-001",
                    message: "Attribute \(minAttribute)=\(minVal) exceeded default upper bound \(safeDefaultUpper) with '\(maxAttribute)' omitted — expanded upper bound.",
                    hint: "Specify '\(maxAttribute)' greater than '\(minAttribute)'.",
                    node: self,
                    session: session,
                    dedupeKey: "attr-range-omitted-max:\(id):\(minAttribute):\(minVal)",
                    deferSessionRecord: true
                )
                if expandedUpper.isFinite && expandedUpper > minVal && (expandedUpper - minVal).isFinite {
                    upper = expandedUpper
                } else {
                    return safeDefaultLower...safeDefaultUpper
                }
            }

        case (nil, let maxVal?):
            upper = maxVal
            if safeDefaultLower < maxVal {
                lower = safeDefaultLower
            } else {
                let expandedLower = maxVal - defaultSpan
                FyreDiagnostics.emit(
                    severity: .warning,
                    category: .attribute,
                    code: "FYRE-ATTR-001",
                    message: "Attribute \(maxAttribute)=\(maxVal) fell below default lower bound \(safeDefaultLower) with '\(minAttribute)' omitted — expanded lower bound.",
                    hint: "Specify '\(minAttribute)' less than '\(maxAttribute)'.",
                    node: self,
                    session: session,
                    dedupeKey: "attr-range-omitted-min:\(id):\(maxAttribute):\(maxVal)",
                    deferSessionRecord: true
                )
                if expandedLower.isFinite && expandedLower < maxVal && (maxVal - expandedLower).isFinite {
                    lower = expandedLower
                } else {
                    return safeDefaultLower...safeDefaultUpper
                }
            }

        case (nil, nil):
            return safeDefaultLower...safeDefaultUpper
        }

        if lower == 0 { lower = 0.0 }
        if upper == 0 { upper = 0.0 }

        if lower == upper {
            FyreDiagnostics.emit(
                severity: .warning,
                category: .attribute,
                code: "FYRE-ATTR-001",
                message: "Degenerate zero-width range \(lower)...\(upper) for '\(minAttribute)'/'\(maxAttribute)' — expanded upper bound.",
                hint: "Ensure '\(minAttribute)' is strictly less than '\(maxAttribute)'.",
                node: self,
                session: session,
                dedupeKey: "attr-range-degen:\(id):\(minAttribute):\(lower)",
                deferSessionRecord: true
            )
            let expandedUpper = lower + defaultSpan
            if expandedUpper.isFinite && expandedUpper > lower && (expandedUpper - lower).isFinite {
                upper = expandedUpper == 0 ? 0.0 : expandedUpper
            } else {
                return safeDefaultLower...safeDefaultUpper
            }
        }

        guard lower < upper, (upper - lower).isFinite else {
            FyreDiagnostics.emit(
                severity: .warning,
                category: .attribute,
                code: "FYRE-ATTR-001",
                message: "Range \(lower)...\(upper) exceeded finite Double span — fell back to \(safeDefaultLower)...\(safeDefaultUpper).",
                hint: "Reduce the span between '\(minAttribute)' and '\(maxAttribute)'.",
                node: self,
                session: session,
                dedupeKey: "attr-range-span:\(id):\(minAttribute)",
                deferSessionRecord: true
            )
            return safeDefaultLower...safeDefaultUpper
        }
        return lower...upper
    }

    /// Reads an attribute with `parse`, and warns when that can't read the value.
    func attributeValue<Value>(
        for name: String,
        expected: String,
        session: FyreTabSession?,
        parse: (String) -> Value?
    ) -> Value? {
        guard let raw = attributeValue(for: name)?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        if let value = parse(raw) { return value }
        FyreDiagnostics.emit(
            severity: .warning,
            category: .attribute,
            code: "FYRE-ATTR-001",
            message: "Ignored invalid attribute \(name)=\"\(raw)\" (expected \(expected)).",
            hint: "Provide \(expected) for '\(name)'.",
            node: self,
            session: session,
            dedupeKey: "attr-value:\(id):\(name):\(raw)",
            deferSessionRecord: true
        )
        return nil
    }

    /// Reads an attribute whose value is written as in a `style`, such as `[.red, .blue]`. `top` is the same as `.top`.
    func syntaxValue<Value: SyntaxConvertible>(
        for name: String,
        expected: String,
        session: FyreTabSession?
    ) -> Value? {
        attributeValue(for: name, expected: expected, session: session) {
            ModifierSyntaxParser.parseExpression($0).flatMap { expression in
                if case .identifier(let name) = expression { Value(syntax: .member(name: name)) } else { Value(syntax: expression) }
            }
        }
    }

    // MARK: - Safe URL Allowlists & Parsing

    /// Security context controlling which URL schemes, relative paths, and userinfo
    /// forms are permitted by ``FyreNode/sanitizedURL(from:relativeTo:context:)``.
    public enum FyreURLContext: String, Sendable, Equatable, CaseIterable {
        case navigation
        case link
        case share
        case image
        case font
        case deepLink = "deep_link"
    }

    /// Default safe web URL schemes (`http`, `https`).
    public nonisolated static let defaultAllowedURLSchemes: Set<String> = ["http", "https"]

    /// Allowed URL schemes for `<Link>` destinations (`http`, `https`, `mailto`, `tel`, `sms`).
    public nonisolated static let linkAllowedURLSchemes: Set<String> = ["http", "https", "mailto", "tel", "sms"]

    /// Allowed URL schemes for `<ShareLink>` and `fyre.share` URL items (`http`, `https`).
    public nonisolated static let shareLinkAllowedURLSchemes: Set<String> = ["http", "https"]

    /// Allowed URL schemes for images such as `<AsyncImage>` (`http`, `https`, and `data` for an image in its address).
    public nonisolated static let remoteImageAllowedURLSchemes: Set<String> = ["http", "https", "data"]

    /// Canonical font filename extension allowlist (`ttf`, `otf`, `woff2`, `ttc`).
    public nonisolated static let allowedFontExtensions: Set<String> = ["ttf", "otf", "woff2", "ttc"]

    private nonisolated static let universallyForbiddenURLSchemes: Set<String> = [
        "javascript", "vbscript", "file", "intent", "content", "blob", "about",
    ]

    private nonisolated static let allowedImageDataMIMETypes: Set<String> = [
        "image/png", "image/jpeg", "image/jpg", "image/gif", "image/webp", "image/avif", "image/heic", "image/heif",
    ]

    private nonisolated static let allowedFontDataMIMETypes: Set<String> = [
        "font/ttf",
        "font/otf",
        "font/woff2",
        "font/sfnt",
        "font/collection",
        "application/font-sfnt",
        "application/x-font-ttf",
        "application/x-font-truetype",
        "application/x-font-opentype",
        "application/vnd.ms-opentype",
    ]

    /// Returns `true` iff `raw` is a clean, allowed font file extension (`ttf`, `otf`, `woff2`, `ttc`)
    /// with no path separators, traversal markers, dots, whitespace, or control bytes.
    public nonisolated static func isAllowedFontExtension(_ raw: String) -> Bool {
        sanitizedFontExtension(raw) != nil
    }

    /// Validates and lowercases a font filename extension against ``allowedFontExtensions``,
    /// returning `nil` for empty, path-traversal, null-byte, multi-dot, or disallowed extensions.
    public nonisolated static func sanitizedFontExtension(_ raw: String) -> String? {
        guard !raw.isEmpty else { return nil }
        for scalar in raw.unicodeScalars {
            guard (scalar.value >= 0x30 && scalar.value <= 0x39)
                || (scalar.value >= 0x41 && scalar.value <= 0x5A)
                || (scalar.value >= 0x61 && scalar.value <= 0x7A)
            else {
                return nil
            }
        }
        let lower = raw.lowercased()
        return allowedFontExtensions.contains(lower) ? lower : nil
    }

    /// Returns `true` if `raw` contains ASCII control characters (`0x00...0x1F`, `0x7F`),
    /// percent-encoded control bytes (`%00`, `%0d`, `%0a`, etc.), or backslashes (`\`, `%5c`).
    public nonisolated static func containsURLInjectionBytes(_ raw: String) -> Bool {
        for scalar in raw.unicodeScalars {
            if scalar.value < 0x20 || scalar.value == 0x7F || scalar.value == 0x5C {
                return true
            }
        }
        let bytes = Array(raw.utf8)
        var i = 0
        while i + 2 < bytes.count {
            if bytes[i] == 0x25 { // '%'
                if let hi = hexNibble(bytes[i + 1]), let lo = hexNibble(bytes[i + 2]) {
                    let decoded = (hi << 4) | lo
                    if decoded < 0x20 || decoded == 0x7F || decoded == 0x5C {
                        return true
                    }
                    i += 3
                    continue
                }
            }
            i += 1
        }
        return false
    }

    private nonisolated static func hexNibble(_ byte: UInt8) -> UInt8? {
        switch byte {
        case 0x30...0x39: return byte - 0x30
        case 0x41...0x46: return byte - 0x41 + 10
        case 0x61...0x66: return byte - 0x61 + 10
        default: return nil
        }
    }

    private nonisolated static func containsPathTraversal(_ rawPath: String) -> Bool {
        guard !rawPath.isEmpty else { return false }
        for piece in rawPath.split(separator: "/", omittingEmptySubsequences: false) {
            let segment = String(piece)
            if segment == ".." {
                return true
            }
            if let decoded = segment.removingPercentEncoding {
                if decoded == ".." || decoded.contains("/") || decoded.contains("\\") || decoded.contains("\0") {
                    return true
                }
                if let doublyDecoded = decoded.removingPercentEncoding,
                   doublyDecoded == ".." || doublyDecoded.contains("/") || doublyDecoded.contains("\\") || doublyDecoded.contains("\0")
                {
                    return true
                }
            }
        }
        return false
    }

    private nonisolated static func extractExplicitScheme(from trimmed: String) -> String? {
        guard let colonIdx = trimmed.firstIndex(of: ":") else { return nil }
        let prefix = trimmed[..<colonIdx]
        guard !prefix.isEmpty else { return nil }
        var isFirst = true
        for scalar in prefix.unicodeScalars {
            if isFirst {
                guard (scalar.value >= 0x41 && scalar.value <= 0x5A)
                    || (scalar.value >= 0x61 && scalar.value <= 0x7A)
                else {
                    return nil
                }
                isFirst = false
            } else {
                guard (scalar.value >= 0x41 && scalar.value <= 0x5A)
                    || (scalar.value >= 0x61 && scalar.value <= 0x7A)
                    || (scalar.value >= 0x30 && scalar.value <= 0x39)
                    || scalar.value == 0x2B // '+'
                    || scalar.value == 0x2D // '-'
                    || scalar.value == 0x2E // '.'
                else {
                    return nil
                }
            }
        }
        return prefix.lowercased()
    }

    private nonisolated static func extractPathForTraversalCheck(from trimmed: String, hasScheme: Bool) -> String {
        var slice = Substring(trimmed)
        if let qIdx = slice.firstIndex(of: "?") {
            slice = slice[..<qIdx]
        }
        if let hIdx = slice.firstIndex(of: "#") {
            slice = slice[..<hIdx]
        }
        if hasScheme, let colonIdx = slice.firstIndex(of: ":") {
            let afterColon = slice[slice.index(after: colonIdx)...]
            if afterColon.hasPrefix("//") {
                let afterSlashes = afterColon.dropFirst(2)
                if let pathStart = afterSlashes.firstIndex(of: "/") {
                    return String(afterSlashes[pathStart...])
                }
                return ""
            }
            return String(afterColon)
        }
        return String(slice)
    }

    /// Context-aware URL sanitizer enforcing the canonical `client-spec` allow/deny matrix
    /// across `navigation`, `link`, `share`, `image`, `font`, and `deep_link`.
    ///
    /// Rejects all control characters (`\r`, `\n`, `\0`), percent-encoded control bytes (`%00`,
    /// `%0d`, `%0a`), backslashes, leading-colon malformed schemes (`:javascript:`), protocol-relative
    /// URLs (`//evil.example`), path traversal (`..`, `%2e%2e`, `%252e%252e`), dangerous schemes
    /// (`javascript:`, `vbscript:`, `file:`, `intent:`, `content:`, `data:text/html`,
    /// `data:image/svg+xml`), and userinfo in deep links.
    public nonisolated static func sanitizedURL(
        from raw: String,
        relativeTo baseURL: URL? = nil,
        context: FyreURLContext
    ) -> URL? {
        guard !containsURLInjectionBytes(raw) else { return nil }
        let trimmed = raw.trimmingCharacters(in: CharacterSet(charactersIn: " "))
        guard !trimmed.isEmpty else { return nil }

        // Reject malformed leading colon (e.g. `:javascript:alert(1)`) and protocol-relative (`//evil`).
        guard !trimmed.hasPrefix(":"), !trimmed.hasPrefix("//") else { return nil }

        // Handle relative paths (`/relative/route`).
        if trimmed.hasPrefix("/") {
            guard context == .navigation || context == .link || context == .image || context == .font else {
                return nil
            }
            let pathPart = extractPathForTraversalCheck(from: trimmed, hasScheme: false)
            guard !containsPathTraversal(pathPart) else { return nil }
            guard let parsedRelative = URL(string: trimmed, encodingInvalidCharacters: false) else {
                return nil
            }
            if let baseURL {
                guard let resolved = URL(string: trimmed, relativeTo: baseURL)?.absoluteURL else {
                    return nil
                }
                return sanitizedURL(from: resolved.absoluteString, relativeTo: nil, context: context)
            }
            return parsedRelative
        }

        // Non-leading-slash relative URLs require a baseURL and a context that permits relative URLs.
        guard let scheme = extractExplicitScheme(from: trimmed) else {
            guard let baseURL,
                  context == .navigation || context == .link || context == .image || context == .font,
                  // Only a colon in the first part of an address can end a scheme.
                  !trimmed.prefix(while: { !"/?#".contains($0) }).contains(":"),
                  !containsPathTraversal(extractPathForTraversalCheck(from: trimmed, hasScheme: false)),
                  let resolved = URL(string: trimmed, relativeTo: baseURL)?.absoluteURL
            else {
                return nil
            }
            return sanitizedURL(from: resolved.absoluteString, relativeTo: nil, context: context)
        }

        guard !universallyForbiddenURLSchemes.contains(scheme) else { return nil }

        if scheme == "data" {
            guard context == .image || context == .font else { return nil }
            let afterScheme = trimmed.dropFirst(5) // drop "data:"
            guard let commaIdx = afterScheme.firstIndex(of: ",") else { return nil }
            let meta = afterScheme[..<commaIdx]
            let payload = afterScheme[afterScheme.index(after: commaIdx)...]
            guard !payload.isEmpty else { return nil }
            let mediaType = meta.split(separator: ";", maxSplits: 1).first?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased() ?? ""
            let allowedMIMEs = (context == .image) ? allowedImageDataMIMETypes : allowedFontDataMIMETypes
            guard allowedMIMEs.contains(mediaType) else { return nil }
            return URL(string: trimmed, encodingInvalidCharacters: false)
        }

        let pathPart = extractPathForTraversalCheck(from: trimmed, hasScheme: true)
        guard !containsPathTraversal(pathPart) else { return nil }

        switch scheme {
        case "http", "https":
            guard let url = URL(string: trimmed, encodingInvalidCharacters: false),
                  let components = URLComponents(url: url, resolvingAgainstBaseURL: true),
                  let host = components.host, !host.isEmpty
            else {
                return nil
            }
            if context == .deepLink, (components.user != nil || components.password != nil) {
                return nil
            }
            return url

        case "fyre":
            guard context == .navigation || context == .deepLink else { return nil }
            guard let url = URL(string: trimmed, encodingInvalidCharacters: false),
                  let components = URLComponents(url: url, resolvingAgainstBaseURL: true),
                  components.user == nil,
                  components.password == nil
            else {
                return nil
            }
            let hasHost = components.host.map { !$0.isEmpty } ?? false
            let hasPath = !components.path.isEmpty && components.path != "/"
            guard hasHost || hasPath else { return nil }
            return url

        case "mailto", "tel", "sms":
            guard context == .link else { return nil }
            guard let url = URL(string: trimmed, encodingInvalidCharacters: false) else { return nil }
            let afterColon = trimmed.dropFirst(scheme.count + 1)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !afterColon.isEmpty else { return nil }
            return url

        default:
            return nil
        }
    }

    /// Parses and validates a raw URL string against `allowedSchemes` without emitting diagnostics.
    ///
    /// Rejects dangerous schemes (`file:`, `javascript:`, `vbscript:`, `intent:`, `content:`), `data:`
    /// addresses of anything but an image, control bytes (`\r`, `\n`, `\0`, `%00`, `%0d`, `%0a`),
    /// malformed `:javascript:`, protocol-relative `//`, path traversal (`..`, `%2e%2e`), schemeless URLs,
    /// `http`/`https` URLs with empty hosts, and `mailto`/`tel`/`sms` URLs with empty payloads.
    public nonisolated static func sanitizedURL(
        from raw: String,
        relativeTo baseURL: URL? = nil,
        allowedSchemes: Set<String> = FyreNode.defaultAllowedURLSchemes
    ) -> URL? {
        guard !containsURLInjectionBytes(raw) else { return nil }
        let trimmed = raw.trimmingCharacters(in: CharacterSet(charactersIn: " "))
        guard !trimmed.isEmpty else { return nil }
        guard !trimmed.hasPrefix(":"), !trimmed.hasPrefix("//") else { return nil }

        if extractExplicitScheme(from: trimmed) == "data" {
            return allowedSchemes.contains("data") ? sanitizedURL(from: trimmed, context: .image) : nil
        }

        let candidate: URL?
        if let baseURL,
           let parsedRelative = URL(string: trimmed, encodingInvalidCharacters: false),
           parsedRelative.scheme == nil
        {
            guard !containsPathTraversal(extractPathForTraversalCheck(from: trimmed, hasScheme: false)) else {
                return nil
            }
            candidate = URL(string: trimmed, relativeTo: baseURL)?.absoluteURL
        } else {
            guard extractExplicitScheme(from: trimmed) != nil else { return nil }
            guard !containsPathTraversal(extractPathForTraversalCheck(from: trimmed, hasScheme: true)) else {
                return nil
            }
            candidate = URL(string: trimmed, encodingInvalidCharacters: false)
        }

        guard let url = candidate,
              let scheme = url.scheme?.lowercased(),
              !scheme.isEmpty,
              !universallyForbiddenURLSchemes.contains(scheme),
              allowedSchemes.contains(scheme)
        else {
            return nil
        }

        guard !containsURLInjectionBytes(url.absoluteString) else { return nil }
        guard !containsPathTraversal(extractPathForTraversalCheck(from: url.absoluteString, hasScheme: true)) else {
            return nil
        }

        if scheme == "http" || scheme == "https" {
            guard let host = url.host, !host.isEmpty else {
                return nil
            }
        } else {
            // Require a non-empty scheme-specific payload (e.g. "mailto:a@b.com", "tel:+15551234").
            let afterColon = url.absoluteString.dropFirst(scheme.count + 1)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !afterColon.isEmpty else {
                return nil
            }
        }

        return url
    }

    /// Safely parses a URL attribute, optionally resolved relative to `baseURL`, enforcing
    /// `allowedSchemes` (defaulting to `http` and `https`) and emitting a `FYRE-ATTR-001`
    /// diagnostic whenever a non-empty URL is malformed or uses a disallowed scheme.
    public func safeURL(
        for name: String,
        relativeTo baseURL: URL? = nil,
        allowedSchemes: Set<String> = FyreNode.defaultAllowedURLSchemes,
        session: FyreTabSession? = nil
    ) -> URL? {
        guard let raw = attributeValue(for: name)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty
        else {
            return nil
        }

        if let validated = Self.sanitizedURL(
            from: raw,
            relativeTo: baseURL,
            allowedSchemes: allowedSchemes
        ) {
            return validated
        }

        let allowedList = allowedSchemes.sorted().joined(separator: ", ")
        FyreDiagnostics.emit(
            severity: .warning,
            category: .attribute,
            code: "FYRE-ATTR-001",
            message: "Ignored invalid or disallowed URL attribute \(name)=\"\(raw)\" (allowed schemes: \(allowedList)).",
            hint: "Use a valid URL with an allowed scheme (\(allowedList)) for '\(name)'.",
            node: self,
            session: session,
            dedupeKey: "attr-url:\(id):\(name):\(raw)",
            deferSessionRecord: true
        )
        return nil
    }

    /// Convenience alias for ``safeURL(for:relativeTo:allowedSchemes:session:)``.
    public func safeURL(
        forKey key: String,
        relativeTo baseURL: URL? = nil,
        allowedSchemes: Set<String> = FyreNode.defaultAllowedURLSchemes,
        session: FyreTabSession? = nil
    ) -> URL? {
        safeURL(for: key, relativeTo: baseURL, allowedSchemes: allowedSchemes, session: session)
    }

    /// Parses a `<Link>` URL attribute using ``linkAllowedURLSchemes`` (`http`, `https`, `mailto`, `tel`, `sms`).
    public func safeLinkURL(
        for name: String,
        relativeTo baseURL: URL? = nil,
        session: FyreTabSession? = nil
    ) -> URL? {
        safeURL(for: name, relativeTo: baseURL, allowedSchemes: Self.linkAllowedURLSchemes, session: session)
    }

    /// Parses a `<ShareLink>` URL attribute using ``shareLinkAllowedURLSchemes`` (`http`, `https`).
    public func safeShareURL(
        for name: String,
        relativeTo baseURL: URL? = nil,
        session: FyreTabSession? = nil
    ) -> URL? {
        safeURL(for: name, relativeTo: baseURL, allowedSchemes: Self.shareLinkAllowedURLSchemes, session: session)
    }

    /// Parses an `<AsyncImage>` URL attribute using ``remoteImageAllowedURLSchemes`` (`http`, `https`, `data`).
    public func safeImageURL(
        for name: String,
        relativeTo baseURL: URL? = nil,
        session: FyreTabSession? = nil
    ) -> URL? {
        safeURL(for: name, relativeTo: baseURL, allowedSchemes: Self.remoteImageAllowedURLSchemes, session: session)
    }
}

// MARK: - Numeric Range Parsing

extension FyreNumberParsing {
    /// Parses a numeric range attribute of the form `"lower...upper"` (closed) or
    /// `"lower..<upper"` (half-open) into `(lower: Double, upper: Double)`.
    ///
    /// - Returns `nil` silently when the attribute is absent or whitespace-only.
    /// - Emits a `FYRE-ATTR-001` warning and returns `nil` when the range operator is missing or
    ///   duplicated, either bound is non-numeric / hex-float / `NaN` / non-finite, or a half-open
    ///   range is empty or inverted (`upper <= lower`).
    /// - For closed ranges (`a...b`), returns `(lower: a, upper: b)` so callers normalize inverted
    ///   (`a > b`) or degenerate (`a == b`) ranges with their existing diagnostics.
    /// - For half-open ranges (`a..<b` with `b > a`), returns `(lower: a, upper: b.nextDown)`.
    @MainActor
    public static func parseNumericRange(
        node: FyreNode,
        attribute: String = "in",
        session: FyreTabSession? = nil
    ) -> (lower: Double, upper: Double)? {
        guard let raw = node.attributeValue(for: attribute) else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        func emitInvalid(_ message: String, hint: String) {
            FyreDiagnostics.emit(
                severity: .warning,
                category: .attribute,
                code: "FYRE-ATTR-001",
                message: message,
                hint: hint,
                node: node,
                session: session,
                dedupeKey: "attr-range:\(node.id):\(attribute):\(trimmed)",
                deferSessionRecord: true
            )
        }

        let closedMatch = trimmed.range(of: "...")
        let halfOpenMatch = trimmed.range(of: "..<")

        let operatorRange: Range<String.Index>
        let isHalfOpen: Bool

        switch (closedMatch, halfOpenMatch) {
        case (let range?, nil):
            guard !trimmed[range.upperBound...].contains("...") else {
                emitInvalid(
                    "Ignored invalid numeric range attribute \(attribute)=\"\(trimmed)\" (multiple range operators).",
                    hint: "Provide a single numeric range such as '0...100' or '0..<100' for '\(attribute)'."
                )
                return nil
            }
            operatorRange = range
            isHalfOpen = false

        case (nil, let range?):
            guard !trimmed[range.upperBound...].contains("..<") else {
                emitInvalid(
                    "Ignored invalid numeric range attribute \(attribute)=\"\(trimmed)\" (multiple range operators).",
                    hint: "Provide a single numeric range such as '0...100' or '0..<100' for '\(attribute)'."
                )
                return nil
            }
            operatorRange = range
            isHalfOpen = true

        case (nil, nil):
            emitInvalid(
                "Ignored invalid numeric range attribute \(attribute)=\"\(trimmed)\" (missing '...' or '..<' range operator).",
                hint: "Provide a numeric range using '...' or '..<' for '\(attribute)' (e.g. '0...100')."
            )
            return nil

        case (_?, _?):
            emitInvalid(
                "Ignored invalid numeric range attribute \(attribute)=\"\(trimmed)\" (multiple or ambiguous range operators).",
                hint: "Provide a single numeric range such as '0...100' or '0..<100' for '\(attribute)'."
            )
            return nil
        }

        let lhsSlice = trimmed[..<operatorRange.lowerBound]
        let rhsSlice = trimmed[operatorRange.upperBound...]

        guard !lhsSlice.hasSuffix("."), !rhsSlice.hasPrefix(".") else {
            emitInvalid(
                "Ignored invalid numeric range attribute \(attribute)=\"\(trimmed)\" (malformed range operator).",
                hint: "Provide a numeric range using '...' or '..<' for '\(attribute)' (e.g. '0...100')."
            )
            return nil
        }

        guard let parsedLower = parseDouble(String(lhsSlice)),
              let parsedUpper = parseDouble(String(rhsSlice))
        else {
            emitInvalid(
                "Ignored invalid numeric range attribute \(attribute)=\"\(trimmed)\" (expected finite decimal bounds).",
                hint: "Provide finite decimal numbers on both sides of '\(isHalfOpen ? "..<" : "...")' for '\(attribute)'."
            )
            return nil
        }

        let lower = parsedLower == 0 ? 0.0 : parsedLower
        let upper = parsedUpper == 0 ? 0.0 : parsedUpper

        if isHalfOpen {
            guard upper > lower else {
                emitInvalid(
                    "Invalid empty or inverted half-open range \(attribute)=\"\(trimmed)\" (upper bound must be strictly greater than lower bound).",
                    hint: "Ensure the lower bound is strictly less than the upper bound for '\(attribute)' (e.g. '0..<100')."
                )
                return nil
            }
            let adjustedUpper = upper.nextDown
            return (lower: lower, upper: adjustedUpper == 0 ? 0.0 : adjustedUpper)
        }

        return (lower: lower, upper: upper)
    }
}
