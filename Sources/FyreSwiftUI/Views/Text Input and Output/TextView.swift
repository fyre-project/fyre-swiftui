//
//  TextView.swift
//  FyreSwiftUI
//

import SwiftUI
import FyreBridge

/// Displays formatted or inline-composed text with context-specific `Text` modifiers.
///
/// ## Attributes
/// * `content`
/// * `verbatim`
/// * `markdown`
/// * `date` (`2026-12-24` or `2026-12-24T18:30`, in the time zone of the user or in one that it names, such as `Z`)
/// * `dateStyle` (`time`, `date`, `relative`, `offset`, `timer`)
/// * `date:start` / `dateStart` and `date:end` / `dateEnd`
/// * `timerInterval:start` / `timerIntervalStart` and `timerInterval:end` / `timerIntervalEnd`, with `pauseTime`,
///   `countsDown` and `showsHours`, as `Text(timerInterval:)`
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

    /// The `<Link>` elements in the text. SwiftUI only says to which address the user has tapped, so each link gets another one.
    @MainActor
    fileprivate final class Links {
        private(set) var nodes: [URL: FyreNode] = [:]
        /// Whether there is Markdown, which can have links of its own.
        var hasMarkdown = false

        func add(_ node: FyreNode, to address: URL) -> URL {
            // Browsers ignore what comes after `:~:`. It only leaves the app if the user copies the text.
            let mark = (address.fragment == nil ? "#" : "") + ":~:\(nodes.count)"
            let url = nodes[address] == nil ? address : URL(string: address.absoluteString + mark) ?? address
            nodes[url] = node
            return url
        }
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

    private var nameStyle: PersonNameComponents.FormatStyle.Style {
        node.attributeValue(for: "nameStyle", strategy: PersonNameComponentsFormatStyleStyleParseStrategy()) ?? .medium
    }

    private var dateStyle: SwiftUI.Text.DateStyle {
        node.attributeValue(for: "dateStyle", strategy: DateStyleParseStrategy()) ?? .date
    }

    var body: some View {
        let context = surroundings.context
        let parser = context.modifierParser
        let fonts = FyreControlHelpers.fonts(of: node, in: context.session)
        let links = Links()
        let resolved = buildText(using: parser, session: context.session, fonts: fonts, links: links)
        // Here, because no view follows what this changes. With an `onAppear` and an `onReceive` for each text, a long page opens later, and takes
        // much longer to close.
        let _ = reportRenderedText(resolved.plainText)
        let (styledText, viewModifiers, usesSizeDependentVariant): (SwiftUI.Text, ModifierCollection, Bool) = {
            if node.hasEffectiveStyle {
                let parsed = parser?.parse(for: node)
                    ?? ModifierParser.parseStatic(for: node)
                if parsed.hasIssues {
                    FyreDiagnostics.reportModifierIssues(parsed, style: node.effectiveStyleDescription, on: node, session: context.session)
                }
                return parsed.applyToTextWithVariant(resolved.text, fonts: fonts)
            } else {
                return (resolved.text, .empty, false)
            }
        }()

        let view = Self.styled(
            Self.variant(of: styledText, sizeDependent: usesSizeDependentVariant), with: viewModifiers.on(node, groupZIndex: surroundings.groupZIndex),
            in: surroundings.environment
        )
        if links.nodes.isEmpty, !links.hasMarkdown {
            view
        } else {
            view.modifier(
                PageLinks(node: node, links: links.nodes.isEmpty ? nil : links, session: context.session, isFrozen: context.isFrozenSnapshot)
            )
        }
    }

    /// A link in Markdown has no element, so the engine does not know it. It can have any address, also a relative one.
    static func openMarkdownLink(
        _ url: URL, in node: FyreNode, session: FyreTabSession?, openURL: OpenURLAction
    ) -> OpenURLAction.Result {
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

    /// Most texts have a style that asks for nothing. With the environment around each of them, a long page would open later.
    @ViewBuilder
    private static func styled(_ text: some View, with modifiers: ModifierCollection, in environment: FyreElementEnvironment?) -> some View {
        if let environment, modifiers.needsEnvironment {
            text.modifier(modifiers).modifier(environment)
        } else {
            text.modifier(modifiers)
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
        fonts: FyrePageFonts? = nil,
        links: Links = Links()
    ) -> ResolvedTextResult {
        let baseResult = buildText(using: parser, session: session, fonts: fonts, links: links)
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
    static func inlineLinkAttributedString(for child: FyreNode, baseURL: URL?) -> AttributedString {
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
        attributed.link = child.linkURL(relativeTo: baseURL)
        return attributed
    }

    private func buildText(
        using parser: ModifierParser?,
        session: FyreTabSession?,
        fonts: FyrePageFonts? = nil,
        links: Links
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
        } else if let interval = node.timerInterval(in: surroundings.timeZone, session: session) {
            let text = SwiftUI.Text(
                timerInterval: interval,
                pauseTime: readDate("pauseTime"),
                countsDown: node.explicitBool(for: "countsDown", session: session) ?? true,
                showsHours: node.explicitBool(for: "showsHours", session: session) ?? true
            )
            let plain = "\(interval.lowerBound.formatted(.iso8601))…\(interval.upperBound.formatted(.iso8601))"
            return ResolvedTextResult(text: text, plainText: plain)
        } else if let markdown {
            links.hasMarkdown = true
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
                if let code = node.currencyCode,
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
                                .textResult(using: parser, session: session, fonts: fonts, links: links)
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
                        var attributed = Self.inlineLinkAttributedString(for: child, baseURL: baseURL)
                        attributed.link = attributed.link.map { links.add(child, to: $0) }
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

/// Follows the links in a text.
private struct PageLinks: ViewModifier {
    let node: FyreNode
    /// `nil` if the text has no `<Link>`. Then this is the same as before when the text changes, and SwiftUI leaves it alone.
    let links: TextView.Links?
    let session: FyreTabSession?
    let isFrozen: Bool

    @Environment(\.openURL) private var openURL

    func body(content: Content) -> some View {
        content.environment(\.openURL, OpenURLAction { open($0) })
    }

    /// The page hears a tap on a `<Link>`, and the engine follows it.
    private func open(_ url: URL) -> OpenURLAction.Result {
        guard let link = links?.nodes[url] else {
            return TextView.openMarkdownLink(url, in: node, session: session, openURL: openURL)
        }
        guard !link.isDisabled else { return .discarded }
        FyreControlHelpers.activate(link, session: session, isFrozenSnapshot: isFrozen)
        return .handled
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
