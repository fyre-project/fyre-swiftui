#if os(macOS)
import Foundation
import SwiftUI
import Testing
@testable import FyreSwiftUI
import FyreTestSupport

/// A rich text is saved as Markdown. When somebody opens the page again, the same text has to be there.
@MainActor
@Suite("The Markdown of a rich text", .oneAtATime, .enabled(if: TextControl.hasRichText))
struct MarkdownTextTests {
    @Test("What the user types stays as it is, and only what would mean something gets a backslash", arguments: [
        ("5*3*2", #"5\*3\*2"#), ("*important*", #"\*important\*"#), ("_note_", #"\_note\_"#), ("~~no~~", #"\~\~no\~\~"#),
        ("[1](2)", #"[1\](2)"#), (#"C:\*temp*"#, #"C:\\\*temp\*"#), ("`a` and `b`", #"\`a\` and \`b\`"#), ("*a\nb*", "\\*a\nb\\*"),
        ("<b>x</b>", #"\<b>x\</b>"#), ("see <https://a.b>", #"see \<https://a.b>"#), ("&amp; &lt;", #"\&amp; \&lt;"#), ("a\\\nb", "a\\\\\nb"),
        ("[a]: b\nc", "\\[a]: b\nc"), ("^[a][b]", #"\^[a][b]"#),
        ("^_^ ^_^", #"^\_^ ^\_^"#), (#"¯\_(ツ)_/¯"#, #"¯\\\_(ツ)\_/¯"#), ("https://a.b/*c*", #"https\://a.b/\*c\*"#),
    ])
    func typed(text: String, markdown: String) {
        #expect(MarkdownText(AttributedString(text)).text == markdown)
        #expect(Self.opened(markdown) == Self.characters(of: AttributedString(text)))
    }

    @Test("Everything else is saved as it is", arguments: [
        "5 * 3 * 2", "5*3", "Price*", "snake_case_name", #"C:\temp"#, "a ` b", "AT&T", "a < b > c", "x[1] (2)", "wow!", "^", "~5",
        "# a\n> b\n1. c\n- d\n+ e\n---", "- [ ] a", "| a | b |", "\"a\" -- 'b'...", "  a  ", "\n\na\n",
    ])
    func unchanged(text: String) {
        #expect(MarkdownText(AttributedString(text)).text == text)
        #expect(Self.opened(text) == Self.characters(of: AttributedString(text)))
    }

    @Test("Foundation makes a link of an address that the user types", arguments: ["https://fyre.dev/a_b", "www.fyre.dev", "ada@fyre.dev"])
    func address(text: String) {
        #expect(MarkdownText(AttributedString(text)).text == text)
        let opened = Self.opened(text)
        #expect(opened.map(\.character) == Array(text.unicodeScalars))
        #expect(opened.allSatisfy { $0.link != nil })
    }

    @Test("A mark also counts next to a letter, a sign or another mark", arguments: [
        ([("a", []), ("(b)", .bold), ("c", [])], "&#97;**(b)**&#99;"),
        ([("これは", []), ("「重要」", .bold), ("です", [])], "これ&#12399;**「重要」**&#12391;す"),
        ([("これは", []), ("重要", .bold), ("です", [])], "これは**重要**です"),
        ([("a", .bold), ("b", .italic)], "**a**_b_"),
        ([("a", .bold), ("b", [.bold, .italic]), ("c", .italic)], "**&#97;_b_**_c_"),
        ([("a ", .strikethrough), ("b", [.strikethrough, .bold]), (" c", .strikethrough)], "~~a **b** c~~"),
        ([(" a ", .bold), ("  ", .bold), ("b\n\nc", .italic)], " **a**   *b*\n\n*c*"),
        ([("a`b", .code), (" ", []), ("`c", .code)], "``a`b`` `` `c ``"),
        ([("  let *x*\n", .code), (" y ", .code)], "`  let *x*`\n`  y  `"),
        ([("read ", .link), ("this", [.link, .bold])], "[read](https://fyre.dev/a_(b)) **[this](https://fyre.dev/a_(b))**"),
        ([("wow!", []), ("[a]", .link)], #"wow\![\[a\]](https://fyre.dev/a_(b))"#),
        ([("a", .otherLink)], #"[a](/x?a=1&amp;lt;=2\))"#),
    ] as [([Part], String)])
    func formats(parts: [Part], markdown: String) {
        let text = Self.text(of: parts)
        #expect(MarkdownText(text).text == markdown)
        #expect(Self.opened(markdown) == Self.characters(of: text))
    }

    /// Each number stands for one text, so a failure always comes back.
    @Test("Of thousands of texts with signs and formats everywhere, each one comes back", arguments: 0..<20)
    func random(group: Int) {
        for number in group * 500..<(group + 1) * 500 {
            var generator = Generator(state: UInt64(number))
            let parts = Self.randomParts(&generator), text = Self.text(of: parts)
            let markdown = MarkdownText(text)
            guard Self.opened(markdown.text) == Self.characters(of: text) else {
                Issue.record("Number \(number): \(parts) is \(markdown.text.debugDescription)")
                return
            }
        }
    }

    @Test("What a page has written means the same after an edit", arguments: [
        "__a__ _b_", "Some <b>bold *x*</b> text", "a <!-- b --> c", "a &amp; b &copy;", #"5 \* 3 \*a\*"#, "``a`b``", "~a~", "# A\n\n- b\n- *c*",
        #"[a\]](b "c")"#, "see https://fyre.dev/a_b now", "![a map](/map.png)", "a![b *c* \\*](d)![b](d) **![e\nf](g)**", "a ![](b)!",
    ])
    func ofThePage(markdown: String) {
        let text = TextEditor.attributedString(fromMarkdown: markdown)
        #expect(Self.opened(MarkdownText(text).text) == Self.characters(of: text))
    }

    @Test("Each character of the text has its place in the Markdown, and the other way round")
    func places() {
        let text = Self.text(of: [("5*3*2 👍🏽 ", []), ("(b)", .bold), ("c", [])])
        let markdown = MarkdownText(text)
        #expect(markdown.text == #"5\*3\*2 👍🏽 **(b)**&#99;"#)
        #expect(markdown.positions(of: 1..<2) == 1..<3)
        #expect(markdown.positions(of: 1..<1) == 1..<1)
        #expect(markdown.positions(of: 11..<14) == 15..<18)
        #expect(markdown.positions(of: 14..<15) == 20..<25)
        #expect(markdown.positions(of: 0..<15) == 0..<25)
        for start in 0..<15 {
            #expect(markdown.characters(at: markdown.positions(of: start..<start + 1)) == start..<start + 1)
        }
    }

    // MARK: - Texts

    struct Formats: OptionSet, Hashable {
        let rawValue: Int
        static let bold = Self(rawValue: 1), italic = Self(rawValue: 2), strikethrough = Self(rawValue: 4)
        static let code = Self(rawValue: 8), link = Self(rawValue: 16), otherLink = Self(rawValue: 32)
    }

    typealias Part = (text: String, formats: Formats)

    private static func text(of parts: [Part]) -> AttributedString {
        parts.reduce(into: AttributedString()) { result, part in
            var text = AttributedString(part.text), intent = InlinePresentationIntent()
            if part.formats.contains(.bold) { intent.insert(.stronglyEmphasized) }
            if part.formats.contains(.italic) { intent.insert(.emphasized) }
            if part.formats.contains(.strikethrough) { intent.insert(.strikethrough) }
            if part.formats.contains(.code) { intent.insert(.code) }
            if !intent.isEmpty { text.inlinePresentationIntent = intent }
            if part.formats.contains(.link) { text.link = URL(string: "https://fyre.dev/a_(b)") }
            if part.formats.contains(.otherLink) { text.link = URL(string: "/x?a=1&lt;=2)") }
            result += text
        }
    }

    /// A character, and what the user sees of its formats. A space shows none, and Foundation finds no code in a link.
    struct Sign: Equatable {
        let character: Unicode.Scalar
        var intent: UInt = 0
        var link: URL?
        var picture: URL?
    }

    private static func opened(_ markdown: String) -> [Sign] { characters(of: TextEditor.attributedString(fromMarkdown: markdown)) }

    private static func characters(of text: AttributedString) -> [Sign] {
        text.runs.flatMap { run in
            text[run.range].unicodeScalars.map { character in
                guard !character.properties.isWhitespace else { return Sign(character: character) }
                let seen: InlinePresentationIntent = run.link == nil ? [.code] : []
                let intent = (run.inlinePresentationIntent ?? []).intersection(seen.union([.stronglyEmphasized, .emphasized, .strikethrough]))
                return Sign(character: character, intent: intent.rawValue, link: run.link, picture: run.imageURL)
            }
        }
    }

    /// SplitMix64
    private struct Generator: RandomNumberGenerator {
        var state: UInt64

        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var bits = state
            bits = (bits ^ (bits >> 30)) &* 0xBF58_476D_1CE4_E5B9
            bits = (bits ^ (bits >> 27)) &* 0x94D0_49BB_1331_11EB
            return bits ^ (bits >> 31)
        }
    }

    private static let signs = [
        "*", "*", "**", "_", "_", "__", "~", "~~", "`", "``", "[", "]", "(", ")", "](", "<", ">", "&", ";", "#", "\\", "\\", "!", "^", ":", "/", ".",
        "-", "+", "|", "=", "\"", "'", "&amp;", "&#42;", "<b>", "</i>", "[1](2)", "![", "^[", "[a]: b\n",
    ]
    private static let letters = ["a", "b", "x", "1", "は", "重", "「", "」", "é", "e\u{301}", "😀", "*\u{fe0f}\u{20e3}", "👨‍👩‍👧", "€", "“", "”"]
    private static let spaces = [" ", " ", "  ", "\n", "\n\n", "\t", "\u{a0}", "\u{3000}", "\u{200b}", " \n", "\\\n"]

    private static func randomParts(_ generator: inout Generator) -> [Part] {
        (0..<Int.random(in: 1...6, using: &generator)).map { _ in
            let text = (0..<Int.random(in: 1...5, using: &generator)).map { _ in
                let kind = [signs, signs, letters, letters, spaces].randomElement(using: &generator)!
                return kind.randomElement(using: &generator)!
            }.joined()
            var formats = Bool.random(using: &generator) ? Formats(rawValue: Int.random(in: 0..<64, using: &generator)) : []
            if formats.contains(.link) { formats.remove(.otherLink) }
            return (text, formats)
        }
    }
}
#endif
