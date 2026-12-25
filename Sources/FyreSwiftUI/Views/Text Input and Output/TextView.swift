//
//  TextView.swift
//  FyreSwiftUI
//

import Combine
import SwiftUI
import FyreBridge

/// For a probe that is never merged: the two listeners that a text had before.
private struct ProbeListeners<Instance>: ViewModifier {
    let text: String
    let instance: Instance
    let onAppear: () -> Void
    let onReceive: (String) -> Void

    func body(content: Content) -> some View {
        content.onAppear(perform: onAppear).onReceive(Just((text, instance))) { text, _ in onReceive(text) }
    }
}

private extension View {
    @ViewBuilder
    func probeListeners(_ isOn: Bool, _ listeners: some ViewModifier) -> some View {
        if isOn { modifier(listeners) } else { self }
    }
}

/// Displays formatted or inline-composed text with context-specific `Text` modifiers.
///
/// ## Attributes
/// * `content`
/// * `verbatim`
/// * `markdown`
/// * `date` (`2026-12-24` or `2026-12-24T18:30`, in the time zone of the user or in one that it names, such as `Z`)
/// * `dateStyle` (`time`, `date`, `relative`, `offset`, `timer`)
/// * `date:start` / `dateStart` and `date:end` / `dateEnd`
/// * `value`
/// * `format` (`dateTime`, `url`, `iso8601`, `number`, `percent`, `currency`, `name`)
/// * `currencyCode`
/// * `nameStyle` (`abbreviated`, `long`, `medium`, `short`)
struct TextView: View {
    static let maxNestingDepth = 64

    let node: FyreNode
    private let surroundings: FyreElementSurroundings

    private struct ResolvedTextResult {
        let text: SwiftUI.Text
        let plainText: String
    }

    private let isNested: Bool
    private let depth: Int

    init(node: FyreNode, in surroundings: FyreElementSurroundings = FyreElementSurroundings()) {
        self.init(node: node, surroundings: surroundings, isNested: false, depth: 0)
    }

    private init(node: FyreNode, surroundings: FyreElementSurroundings, isNested: Bool, depth: Int) {
        self.node = node
        self.surroundings = surroundings
        self.isNested = isNested
        self.depth = depth
    }

    private var content: String? {
        node.attributeValue(for: "content")
    }

    private var verbatim: String? {
        node.attributeValue(for: "verbatim")
    }

    private var markdown: String? {
        node.attributeValue(for: "markdown")
    }

    private var date: Date? {
        readDate("date")
    }

    private var dateStart: Date? {
        readDate("date:start") ?? readDate("dateStart")
    }

    private var dateEnd: Date? {
        readDate("date:end") ?? readDate("dateEnd")
    }

    private func readDate(_ name: String) -> Date? {
        node.attributeValue(for: name).flatMap { FyreDates(in: surroundings.timeZone).read($0) }
    }

    private var value: String? {
        node.attributeValue(for: "value")
    }

    private var format: String? {
        node.attributeValue(for: "format")
    }

    private var currencyCode: String? {
        guard let raw = node.attributeValue(for: "currencyCode")?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        return raw
    }

    private var nameStyle: PersonNameComponents.FormatStyle.Style {
        node.attributeValue(for: "nameStyle", strategy: PersonNameComponentsFormatStyleStyleParseStrategy()) ?? .medium
    }

    private var dateStyle: SwiftUI.Text.DateStyle {
        node.attributeValue(for: "dateStyle", strategy: DateStyleParseStrategy()) ?? .date
    }

    var body: some View {
        let _ = ProbeRuns.note("text")
        let context = surroundings.context
        let parser = context.modifierParser
        let fonts = FyreControlHelpers.fonts(of: node, in: context.session, engine: context.engine)
        let resolved = buildText(using: parser, session: context.session, fonts: fonts)
        // Here, because no view follows what this changes. With an `onAppear`, a page with many texts takes much longer on macOS 15, where
        // SwiftUI copies all actions that wait whenever one more comes.
        let hasListeners = ProbeParts.off.contains("newtext")
        let _ = hasListeners ? () : reportRenderedText(resolved.plainText)
        let (styledText, viewModifiers, shouldHideForBlockDisplay, usesSizeDependentVariant):
            (SwiftUI.Text, ModifierCollection, Bool, Bool) = {
            if node.hasEffectiveStyle {
                let parsed = parser?.parse(for: node)
                    ?? ModifierParser.parseStatic(for: node)
                if parsed.hasIssues {
                    FyreDiagnostics.reportModifierIssues(parsed, style: node.effectiveStyleDescription, on: node, session: context.session)
                }
                return parsed.applyToTextWithFontDisplay(resolved.text, fonts: fonts)
            } else {
                return (resolved.text, .empty, false, false)
            }
        }()

        Self.variant(of: styledText, sizeDependent: usesSizeDependentVariant)
            .opacity(shouldHideForBlockDisplay ? 0 : 1)
            .probe("inner", node, viewModifiers.on(node))
            .probe("links", node, PageLinks(node: node, session: context.session))
            .probeListeners(hasListeners, ProbeListeners(
                text: resolved.plainText, instance: node.instanceID,
                onAppear: { reportRenderedText(resolved.plainText) }, onReceive: { reportRenderedText($0) }
            ))
    }

    /// What a tap on a link in the text does. Markdown can hold any address, also a relative one.
    static func linkAction(for node: FyreNode, session: FyreTabSession?, openURL: OpenURLAction) -> OpenURLAction {
        OpenURLAction { url in
            let page = FyreControlHelpers.pageURL(of: node, in: session)
            if let url = FyreNode.sanitizedURL(from: url.absoluteString, relativeTo: page, context: .link) {
                session?.finishTyping(before: node.id)
                openURL(url)
                return .handled
            }
            FyreDiagnostics.emit(
                code: .attr001,
                message: "Did not open '\(url.absoluteString)'.",
                hint: FyreNode.FyreURLContext.link.rule,
                node: node,
                session: session
            )
            return .discarded
        }
    }

    @ViewBuilder
    private static func variant(of text: SwiftUI.Text, sizeDependent: Bool) -> some View {
        if sizeDependent {
            text.textVariant(.sizeDependent)
        } else {
            text
        }
    }

    private func reportRenderedText(_ text: String) {
        guard !isNested, !surroundings.context.isFrozenSnapshot else { return }
        surroundings.context.session?.updateRenderedText(text, for: node)
    }

    /// Returns the text content with text-specific modifiers applied, preserving `SwiftUI.Text`
    /// for inline nested composition.
    var textContent: SwiftUI.Text {
        textContent(using: nil, session: nil)
    }

    func textContent(
        using parser: ModifierParser?,
        session: FyreTabSession? = nil,
        fonts: FyrePageFonts? = nil
    ) -> SwiftUI.Text {
        textResult(using: parser, session: session, fonts: fonts).text
    }

    private func textResult(
        using parser: ModifierParser?,
        session: FyreTabSession? = nil,
        fonts: FyrePageFonts? = nil
    ) -> ResolvedTextResult {
        let baseResult = buildText(using: parser, session: session, fonts: fonts)
        if node.hasEffectiveStyle {
            let parsed = parser?.parse(for: node)
                ?? ModifierParser.parseStatic(for: node)
            if parsed.hasIssues {
                FyreDiagnostics.reportModifierIssues(parsed, style: node.effectiveStyleDescription, on: session.map { _ in node } ?? node, session: session)
            }
            let (modifiedText, _) = parsed.applyToText(baseResult.text, fonts: fonts)
            return ResolvedTextResult(
                text: modifiedText,
                plainText: baseResult.plainText
            )
        } else {
            return baseResult
        }
    }

    /// Constructs an inline `<Link>` `AttributedString` directly without Markdown interpolation,
    /// safely preserving URLs containing `)` and literal Markdown metacharacters in the link text,
    /// falling back to `title` when child text is empty.
    @MainActor
    static func inlineLinkAttributedString(
        for child: FyreNode,
        baseURL: URL?,
        session: FyreTabSession? = nil
    ) -> AttributedString {
        var normalizedLabel = Self.normalizeTextSegment(
            child.textContent,
            isFirst: true,
            isLast: true,
            isNested: true
        )
        if normalizedLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let title = child.attributeValue(for: "title"), !title.isEmpty
        {
            normalizedLabel = title
        }
        var attributed = AttributedString(normalizedLabel)
        attributed.link = child.linkURL(relativeTo: baseURL, session: session)
        return attributed
    }

    private func buildText(
        using parser: ModifierParser?,
        session: FyreTabSession?,
        fonts: FyrePageFonts? = nil
    ) -> ResolvedTextResult {
        if let content {
            return ResolvedTextResult(text: SwiftUI.Text(content), plainText: content)
        } else if let verbatim {
            return ResolvedTextResult(text: SwiftUI.Text(verbatim: verbatim), plainText: verbatim)
        } else if let date {
            let plain = node.attributeValue(for: "date") ?? date.formatted()
            return ResolvedTextResult(text: SwiftUI.Text(date, style: dateStyle), plainText: plain)
        } else if let dateStart, let dateEnd {
            let lower: Date
            let upper: Date
            if dateStart <= dateEnd {
                lower = dateStart
                upper = dateEnd
            } else {
                FyreDiagnostics.emit(
                    code: .attr001,
                    message: "Normalized inverted date range on <Text> (dateStart > dateEnd).",
                    hint: "Ensure 'date:start'/'dateStart' is less than or equal to 'date:end'/'dateEnd'.",
                    node: node,
                    session: session,
                    dedupeKey: "text-daterange:\(node.id):\(dateStart.timeIntervalSinceReferenceDate):\(dateEnd.timeIntervalSinceReferenceDate)",
                    deferSessionRecord: true
                )
                lower = dateEnd
                upper = dateStart
            }
            let plain = "\(lower.formatted(.iso8601))…\(upper.formatted(.iso8601))"
            return ResolvedTextResult(text: SwiftUI.Text(lower...upper), plainText: plain)
        } else if let markdown {
            let options = AttributedString.MarkdownParsingOptions(
                interpretedSyntax: .inlineOnlyPreservingWhitespace
            )
            if let attributed = try? AttributedString(markdown: markdown, options: options) {
                return ResolvedTextResult(
                    text: SwiftUI.Text(attributed),
                    plainText: String(attributed.characters)
                )
            }
            return ResolvedTextResult(text: SwiftUI.Text(verbatim: markdown), plainText: markdown)
        } else if let format {
            let innerText = value ?? node.textContent.trimmingCharacters(in: .whitespacesAndNewlines)
            switch format {
            case "dateTime":
                if let parsedDate = FyreDates(in: surroundings.timeZone).read(innerText)
                    ?? (try? Date(innerText, strategy: .dateTime)) {
                    return ResolvedTextResult(
                        text: SwiftUI.Text(parsedDate, format: .dateTime),
                        plainText: parsedDate.formatted(.dateTime)
                    )
                }
                return ResolvedTextResult(text: SwiftUI.Text(innerText), plainText: innerText)
            case "url":
                if let url = URL(string: innerText) {
                    return ResolvedTextResult(
                        text: SwiftUI.Text(url, format: .url),
                        plainText: url.formatted(.url)
                    )
                }
                return ResolvedTextResult(text: SwiftUI.Text(innerText), plainText: innerText)
            case "iso8601":
                if let parsedDate = FyreDates(in: surroundings.timeZone).read(innerText) {
                    return ResolvedTextResult(
                        text: SwiftUI.Text(parsedDate, format: .iso8601),
                        plainText: parsedDate.formatted(.iso8601)
                    )
                }
                return ResolvedTextResult(text: SwiftUI.Text(innerText), plainText: innerText)
            case "number":
                if let number = FyreNumberParsing.parseDouble(innerText) {
                    return ResolvedTextResult(
                        text: SwiftUI.Text(number, format: .number),
                        plainText: number.formatted(.number)
                    )
                }
                return ResolvedTextResult(text: SwiftUI.Text(innerText), plainText: innerText)
            case "percent":
                if let number = FyreNumberParsing.parseDouble(innerText) {
                    return ResolvedTextResult(
                        text: SwiftUI.Text(number, format: .percent),
                        plainText: number.formatted(.percent)
                    )
                }
                return ResolvedTextResult(text: SwiftUI.Text(innerText), plainText: innerText)
            case "currency":
                if let code = currencyCode,
                   !code.isEmpty,
                   let number = FyreNumberParsing.parseDouble(innerText) {
                    return ResolvedTextResult(
                        text: SwiftUI.Text(number, format: .currency(code: code)),
                        plainText: number.formatted(.currency(code: code))
                    )
                }
                return ResolvedTextResult(text: SwiftUI.Text(innerText), plainText: innerText)
            case "name":
                if let nameComponents = try? PersonNameComponents(innerText) {
                    return ResolvedTextResult(
                        text: SwiftUI.Text(nameComponents, format: .name(style: nameStyle)),
                        plainText: nameComponents.formatted(.name(style: nameStyle))
                    )
                }
                return ResolvedTextResult(text: SwiftUI.Text(innerText), plainText: innerText)
            default:
                return ResolvedTextResult(text: SwiftUI.Text(innerText), plainText: innerText)
            }
        } else {
            enum InlinePiece {
                case text(String)
                case element(FyreNode)
            }

            // Exclude `.comment` and `.template` nodes BEFORE boundary trimming and coalesce
            // adjacent `.text` nodes so comments between words never create double spaces.
            let rawChildren = node.nonTemplateChildren().filter {
                $0.kind != .comment && $0.kind != .template
            }
            var pieces: [InlinePiece] = []
            pieces.reserveCapacity(rawChildren.count)
            for child in rawChildren {
                switch child.kind {
                case .text:
                    if case let .text(existing) = pieces.last {
                        pieces[pieces.count - 1] = .text(existing + child.textValue)
                    } else {
                        pieces.append(.text(child.textValue))
                    }
                case .element:
                    pieces.append(.element(child))
                default:
                    break
                }
            }

            var parts: [SwiftUI.Text] = []
            parts.reserveCapacity(pieces.count)
            var plainText = ""

            for (index, piece) in pieces.enumerated() {
                let isFirst = (index == 0)
                let isLast = (index == pieces.count - 1)

                switch piece {
                case .element(let child):
                    switch child.tagName {
                    case "Text":
                        if depth < Self.maxNestingDepth {
                            let nested = TextView(node: child, surroundings: surroundings, isNested: true, depth: depth + 1)
                                .textResult(using: parser, session: session, fonts: fonts)
                            parts.append(nested.text)
                            plainText.append(nested.plainText)
                        } else {
                            FyreDiagnostics.emit(
                                code: .view002,
                                message: "Nested <Text> exceeded maximum depth (\(Self.maxNestingDepth)) — flattening remaining text.",
                                hint: "Reduce deeply nested <Text> elements.",
                                node: child,
                                session: session,
                                dedupeKey: "text-depth:\(child.id)",
                                deferSessionRecord: true
                            )
                            let flattened = child.textContent
                            parts.append(SwiftUI.Text(verbatim: flattened))
                            plainText.append(flattened)
                        }
                    case "Link":
                        let baseURL = FyreControlHelpers.pageURL(of: node, in: session)
                        let attributed = Self.inlineLinkAttributedString(for: child, baseURL: baseURL, session: session)
                        var linkText = SwiftUI.Text(attributed)
                        if child.hasEffectiveStyle {
                            let parsed = parser?.parse(for: child)
                                ?? ModifierParser.parseStatic(for: child)
                            if parsed.hasIssues {
                                FyreDiagnostics.reportModifierIssues(parsed, style: child.effectiveStyleDescription, on: child, session: session)
                            }
                            let (modifiedText, _) = parsed.applyToText(linkText, fonts: fonts)
                            linkText = modifiedText
                        }
                        parts.append(linkText)
                        plainText.append(String(attributed.characters))
                    case "Image":
                        if let image = ImageView(node: child).imageContent(using: parser, session: session) {
                            parts.append(SwiftUI.Text("\(image)"))
                        }
                    default:
                        FyreDiagnostics.emit(
                            code: .view002,
                            message: "Unsupported child element '<\(child.tagName)>' inside <Text> — only <Text>, <Link>, and <Image> can be composed inline.",
                            hint: "Move '<\(child.tagName)>' outside <Text> or wrap siblings in an <HStack>.",
                            node: child,
                            session: session,
                            dedupeKey: "text-child:\(node.id):\(child.id):\(child.tagName)",
                            deferSessionRecord: true
                        )
                    }
                case .text(let rawText):
                    let normalized = Self.normalizeTextSegment(
                        rawText,
                        isFirst: isFirst,
                        isLast: isLast,
                        isNested: isNested
                    )
                    if !normalized.isEmpty {
                        parts.append(SwiftUI.Text(verbatim: normalized))
                        plainText.append(normalized)
                    }
                }
            }

            guard let first = parts.first else {
                return ResolvedTextResult(
                    text: SwiftUI.Text(verbatim: ""),
                    plainText: plainText
                )
            }
            let combined = parts.dropFirst().reduce(first) { accumulated, next in
                SwiftUI.Text("\(accumulated)\(next)")
            }
            return ResolvedTextResult(
                text: combined,
                plainText: plainText
            )
        }
    }

    /// Collapses template whitespace runs into single spaces while preserving meaningful spaces
    /// between inline spans and trimming leading/trailing template indentation on block edges.
    /// Only the white space of XML counts: a non-breaking space stays as it is.
    static func normalizeTextSegment(
        _ raw: String,
        isFirst: Bool = true,
        isLast: Bool = true,
        isNested: Bool = false
    ) -> String {
        guard !raw.isEmpty else { return "" }

        var collapsed = ""
        collapsed.reserveCapacity(raw.count)
        var previousWasWhitespace = false

        for character in raw {
            if character.isXMLWhitespace {
                if !previousWasWhitespace {
                    collapsed.append(" ")
                    previousWasWhitespace = true
                }
            } else {
                collapsed.append(character)
                previousWasWhitespace = false
            }
        }

        let startsWithNewline = raw.prefix(while: \.isXMLWhitespace).contains(where: \.isNewline)
        let endsWithNewline = raw.reversed().prefix(while: \.isXMLWhitespace).contains(where: \.isNewline)

        if isFirst && (!isNested || startsWithNewline) && collapsed.first == " " {
            collapsed.removeFirst()
        }
        if isLast && (!isNested || endsWithNewline) && collapsed.last == " " {
            collapsed.removeLast()
        }

        return collapsed
    }
}

/// Lets the links in a text, and a `<Link>`, open as those of a page do.
struct PageLinks: ViewModifier {
    let node: FyreNode
    let session: FyreTabSession?

    @Environment(\.openURL) private var openURL

    func body(content: Content) -> some View {
        content.environment(\.openURL, TextView.linkAction(for: node, session: session, openURL: openURL))
    }
}

/// A style for formatting a date.
///
/// Possible values:
/// * `time`
/// * `date`
/// * `relative`
/// * `offset`
/// * `timer`
struct DateStyleParseStrategy: ParseStrategy, Sendable {
    func parse(_ value: String) throws -> SwiftUI.Text.DateStyle {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = trimmed.hasPrefix(".") ? String(trimmed.dropFirst()) : trimmed
        switch normalized {
        case "time":
            return .time
        case "date":
            return .date
        case "relative":
            return .relative
        case "offset":
            return .offset
        case "timer":
            return .timer
        default:
            throw FyreControlParseError()
        }
    }
}

struct PersonNameComponentsFormatStyleStyleParseStrategy: ParseStrategy, Sendable {
    func parse(_ value: String) throws -> PersonNameComponents.FormatStyle.Style {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = trimmed.hasPrefix(".") ? String(trimmed.dropFirst()) : trimmed
        switch normalized {
        case "abbreviated":
            return .abbreviated
        case "long":
            return .long
        case "medium":
            return .medium
        case "short":
            return .short
        default:
            throw FyreControlParseError()
        }
    }
}
