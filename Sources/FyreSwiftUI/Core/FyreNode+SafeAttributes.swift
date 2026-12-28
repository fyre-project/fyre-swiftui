import CoreGraphics
import Foundation
import FyreBridge

/// Central validated attribute extractors on ``FyreNode``.
///
/// Mirrors browser WebIDL/CSS coercion: invalid, `NaN`, non-finite, C99 hex-float,
/// or inverted numeric/range values are rejected or clamped once at the read boundary so
/// individual views and add-ons never trap on malformed markup attributes.
extension FyreNode {
    // MARK: - True and False

    /// Reads an attribute that only has to be there, such as `disabled`.
    ///
    /// It is true without a value, and with `"true"`, `"1"` or its own name. Without the attribute, it is false.
    public func presenceBool(for name: String, session: FyreTabSession? = nil) -> Bool {
        bool(for: name, isPresence: true, session: session) ?? false
    }

    /// Reads an attribute of a view that has a default of its own, such as `showsIndicators`.
    ///
    /// It is true without a value, and with `"true"` or `"1"`, and false with `"false"` or `"0"`. Returns `nil` if it is missing or says something else.
    /// Then the default counts. An `aria-` attribute without a value also means the default, as WAI-ARIA says.
    public func explicitBool(for name: String, session: FyreTabSession? = nil) -> Bool? {
        bool(for: name, isPresence: false, session: session)
    }

    /// The interval of a `<ProgressView>` or `<Text>` that runs by itself, from `timerInterval:start` to `timerInterval:end`.
    func timerInterval(in timeZone: TimeZone, session: FyreTabSession?) -> ClosedRange<Date>? {
        func date(_ name: String) -> Date? {
            attributeValue(for: name).flatMap { FyreDates(in: timeZone).read($0) }
        }
        reportUnknown("timerIntervalStart", "timerIntervalEnd", instead: "timerInterval:start and timerInterval:end", session: session)
        guard let start = date("timerInterval:start"), let end = date("timerInterval:end") else { return nil }
        if start > end {
            FyreDiagnostics.emit(
                code: .attr001,
                message: "Normalized inverted <\(tagName)> timerInterval (start > end).",
                hint: "Ensure 'timerInterval:start' is earlier than or equal to 'timerInterval:end'.",
                node: self,
                session: session,
                dedupeKey: "timer-inv:\(id):\(start.timeIntervalSinceReferenceDate):\(end.timeIntervalSinceReferenceDate)",
                deferSessionRecord: true
            )
            return end...start
        }
        return start...end
    }

    /// The value of a boolean attribute (VML 3.4), or `nil` if it is not a known one, or if the default counts.
    nonisolated static func parseBool(_ raw: String, for name: String, isPresence: Bool) -> Bool? {
        switch raw {
        case "true", "1": true
        case "false", "0": false
        case "": meansDefault(raw, for: name) ? nil : true
        case name: isPresence ? true : nil
        default: nil
        }
    }

    /// Whether an attribute is there and says nothing: `aria-selected` without a value.
    private nonisolated static func meansDefault(_ raw: String, for name: String) -> Bool {
        raw.isEmpty && name.hasPrefix("aria-")
    }

    func bool(for name: String, isPresence: Bool, session: FyreTabSession? = nil) -> Bool? {
        guard let raw = attributeValue(for: name) else { return nil }
        if let value = Self.parseBool(raw, for: name, isPresence: isPresence) { return value }
        if Self.meansDefault(raw, for: name) { return nil }
        let allowed = "\"true\", \"1\"\(isPresence ? ", \"\(name)\"" : ""), \"false\" or \"0\""
        FyreDiagnostics.emit(
            code: .attr001,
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
                code: .attr001,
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
    func finiteCGFloat(for name: String, session: FyreTabSession? = nil) -> CGFloat? {
        finiteDouble(for: name, session: session).map(CGFloat.init(limiting:))
    }

    /// Parses a finite non-negative `CGFloat` attribute (`>= 0`).
    func nonNegativeCGFloat(for name: String, session: FyreTabSession? = nil) -> CGFloat? {
        guard let value = finiteDouble(for: name, session: session) else {
            return nil
        }
        guard value >= 0 else {
            FyreDiagnostics.emit(
                code: .attr001,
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
    func positiveDouble(for name: String, session: FyreTabSession? = nil) -> Double? {
        guard let value = finiteDouble(for: name, session: session) else {
            return nil
        }
        guard value > 0 else {
            FyreDiagnostics.emit(
                code: .attr001,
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
    func positiveCGFloat(for name: String, session: FyreTabSession? = nil) -> CGFloat? {
        guard let value = positiveDouble(for: name, session: session) else {
            return nil
        }
        let cgValue = CGFloat(limiting: value)
        guard cgValue > 0 else {
            FyreDiagnostics.emit(
                code: .attr001,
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
    func clampedDouble(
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
    func safeClosedRange(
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
                    code: .attr001,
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
                    code: .attr001,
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
                    code: .attr001,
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
                code: .attr001,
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
                code: .attr001,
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

    /// Reads an attribute in a way of your own, such as a word, or several with commas in between.
    ///
    /// ```swift
    /// enum Side: String { case leading, trailing }
    ///
    /// let side = node.attributeValue(
    ///     for: "side", expected: "\"leading\" or \"trailing\"", session: page.session, parse: Side.init
    /// ) ?? .leading
    /// ```
    ///
    /// `parse` gets the text without the spaces around it, and returns `nil` if it cannot read it. Then this is `nil`, too, as without the
    /// attribute, and the author of the page reads what was `expected`. An attribute is plain data, so do not expect Swift code there.
    public func attributeValue<Value>(
        for name: String,
        expected: String,
        session: FyreTabSession? = nil,
        parse: (String) -> Value?
    ) -> Value? {
        attributeValue(for: name, expected: expected, wordsOfSomeSystems: [], session: session, parse: parse)
    }

    /// Reads an attribute with words that not every system has, or only its newer versions. `parse` returns `nil` for those that this system
    /// does not have, and the author of the page reads that it does not have them. `expected` names the ones that it has.
    func attributeValue<Value>(
        for name: String,
        expected: String,
        wordsOfSomeSystems: [String],
        session: FyreTabSession?,
        parse: (String) -> Value?
    ) -> Value? {
        guard let raw = attributeValue(for: name)?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        if let value = parse(raw) { return value }
        let words = raw.words
        let missing = wordsOfSomeSystems.first { word in
            words.contains { $0.caseInsensitiveCompare(word) == .orderedSame } && parse(word) == nil
        }
        FyreDiagnostics.emit(
            code: .attr001,
            message: missing.map { "Ignored \(name)=\"\(raw)\", because \(FyreTargetPlatform.runningSystem) does not have \($0)." }
                ?? "Ignored invalid attribute \(name)=\"\(raw)\" (expected \(expected)).",
            hint: "Provide \(expected) for '\(name)'.",
            node: self,
            session: session,
            dedupeKey: "attr-value:\(id):\(name):\(raw)",
            deferSessionRecord: true
        )
        return nil
    }

    /// Reads what an attribute says in plain words, such as `leading`, or `horizontal,vertical`.
    func words<Strategy: PlainWords>(for name: String, _ strategy: Strategy, session: FyreTabSession?) -> Strategy.ParseOutput? {
        attributeValue(for: name, expected: Strategy.expected, wordsOfSomeSystems: Strategy.wordsOfSomeSystems, session: session) {
            try? strategy.parse($0)
        }
    }

    /// Reads a word that stands for the value with this name in SwiftUI, such as `perceptual`.
    func value<Value: SyntaxConvertible>(
        for name: String, expected: String, wordsOfSomeSystems: [String] = [], session: FyreTabSession?
    ) -> Value? {
        attributeValue(for: name, expected: expected, wordsOfSomeSystems: wordsOfSomeSystems, session: session) {
            Value(syntax: .member(name: $0))
        }
    }

    /// Tells the author of the page that these attributes mean nothing, and which ones count instead.
    func reportUnknown(_ names: String..., instead: String, session: FyreTabSession?) {
        for name in names {
            guard let raw = attributeValue(for: name) else { continue }
            FyreDiagnostics.emit(
                code: .attr001, message: "Ignored \(name)=\"\(raw)\", because <\(tagName)> has no such attribute.", hint: "Write \(instead).",
                node: self, session: session, dedupeKey: "attr-unknown:\(id):\(name)", deferSessionRecord: true
            )
        }
    }

    /// Reads a list of values with parts, which stands in the attribute as JSON, such as `[{"color": "red", "location": 0}]`.
    func json<Value: Decodable>(for name: String, example: String, session: FyreTabSession?) -> Value? {
        attributeValue(for: name, expected: "JSON such as \(example)", session: session) {
            try? JSONDecoder().decode(Value.self, from: Data($0.utf8))
        }
    }

    // MARK: - Control Characters

    /// Returns `true` if `raw` contains ASCII control characters (`0x00...0x1F`, `0x7F`),
    /// percent-encoded control bytes (`%00`, `%0d`, `%0a`, etc.), or backslashes (`\`, `%5c`).
    nonisolated static func containsURLInjectionBytes(_ raw: String) -> Bool {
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
}
