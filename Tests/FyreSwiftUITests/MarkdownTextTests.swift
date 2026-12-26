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
        ([("read ", .link), ("this", [.link, .bold])], "[read **this**](https://fyre.dev/a_(b))"),
        ([("wow!", []), ("[a]", .link)], #"wow\![\[a\]](https://fyre.dev/a_(b))"#),
        ([("a", .otherLink)], #"[a](/x?a=1&amp;lt;=2\) "a \"*b* _c_\" `d` ~~ <e> &amp; [f](g)")"#),
    ] as [([Part], String)])
    func formats(parts: [Part], markdown: String) {
        let text = Self.text(of: parts)
        #expect(MarkdownText(text).text == markdown)
        #expect(Self.opened(markdown) == Self.characters(of: text))
    }

    /// Each number stands for one text, so a failure always comes back.
    @Test("Of thousands of texts with signs and formats everywhere, each one comes back", arguments: 0..<20)
    func random(group: Int) {
        for number in group * 250..<(group + 1) * 250 {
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

    /// Of a link, Foundation only says which words it has.
    @Test("A picture inside of a link stays there", arguments: [
        "[![a map](/map.png)](/shop)", "Our shop: [![a map](/map.png)](/shop)!", "[Go to ![a map](/map.png) now](/shop)",
        "[![a](b)![c](d) ![e](f)](g)", "[![a](b)](c)[![a](b)](d)", "[a](b) **[![c](d)](e)** ![f](g)", "é\n👍🏽 [👍🏽 ![é\n](a)](b) c",
        #"[\[a\] ![b \*c\* \]](d)](e_\(f)"#, "[![](/map.png)](/shop) [a ![](b)](c)", "`[![](a)](b)` [![c](d)](e)", "[![a](b)",
    ])
    func linkedPictures(markdown: String) {
        let text = TextEditor.attributedString(fromMarkdown: markdown)
        #expect(MarkdownText(text).text == markdown)
    }

    @Test("A picture inside of a link is also found in a text from another system, whose lines end with two signs")
    func linkedPictureAfterLineBreaks() {
        let text = TextEditor.attributedString(fromMarkdown: "a\r\nb\r\n[![c](d)](e)")
        #expect(MarkdownText(text).text == "a\nb\n[![c](d)](e)")
    }

    @Test("The client knows after each edit which words of a link describe a picture", arguments: [
        ([.types("x", in: 5..<5)], "Here x[![a map](/map.png)](/shop) now"), ([.types("x", in: 8..<8)], "Here [![a mxap](/map.png)](/shop) now"),
        ([.types("x", in: 6..<10)], "Here [![ax](/map.png)](/shop) now"), ([.types("x", in: 5..<10)], "Here x now"),
        ([.cuts(5..<10), .pastes(in: 9..<9)], "Here  now[![a map](/map.png)](/shop)"),
        // Some of the letters are only a text there, but still a link.
        ([.copies(7..<10), .pastes(in: 14..<14)], "Here [![a map](/map.png)](/shop) now[map](/shop)"),
    ] as [([UserEdit], String)])
    func editsOfLinkedPictures(edits: [UserEdit], markdown: String) {
        #expect(Self.markdown(of: "Here [![a map](/map.png)](/shop) now", after: edits) == markdown)
    }

    @Test("The client knows after each edit which words describe a picture", arguments: [
        ([.types("x", in: 5..<5)], "Here x![a map](/map.png) now"), ([.types("x", in: 10..<10)], "Here ![a map](/map.png)x now"),
        ([.types("x", in: 8..<8), .types("y", in: 9..<9)], "Here ![a mxyap](/map.png) now"), ([.types("x", in: 0..<0)], "xHere ![a map](/map.png) now"),
        // In the place of some of the words, of all of them, and of what is around them, too.
        ([.types("x", in: 6..<10)], "Here ![ax](/map.png) now"), ([.types("x", in: 5..<7)], "Here ![xmap](/map.png) now"),
        ([.types("x", in: 5..<10)], "Here x now"), ([.types("x", in: 3..<7)], "Herx![map](/map.png) now"), ([.types("x", in: 8..<12)], "Here ![a m](/map.png)xow"),
        // All of the words go to another place, also with letters in them that the user has typed.
        ([.copies(5..<10), .pastes(in: 14..<14)], "Here ![a map](/map.png) now![a map](/map.png)"),
        ([.cuts(5..<10), .pastes(in: 9..<9)], "Here  now![a map](/map.png)"),
        ([.types("x", in: 8..<8), .cuts(5..<11), .pastes(in: 9..<9)], "Here  now![a mxap](/map.png)"),
        // Some of the letters are only a text there.
        ([.copies(7..<10), .pastes(in: 14..<14)], "Here ![a map](/map.png) nowmap"), ([.cuts(7..<10), .pastes(in: 11..<11)], "Here ![a ](/map.png) nowmap"),
        ([.copies(7..<10), .pastes(in: 14..<14), .cuts(5..<10)], "Here  nowmap"),
        // The user undoes it.
        ([.cuts(7..<10), .pastes(in: 7..<7)], "Here ![a map](/map.png) now"), ([.cuts(5..<7), .pastes(in: 5..<5)], "Here ![a map](/map.png) now"),
    ] as [([UserEdit], String)])
    func pictures(edits: [UserEdit], markdown: String) {
        #expect(Self.markdown(of: "Here ![a map](/map.png) now", after: edits) == markdown)
    }

    @Test("The words of a link keep their formats", arguments: [
        "Read [the **new** terms](/terms)", "[*a* ~~b~~ `c`](/d)", "[`a` b](/d)", "[`a`](/d)", "**[a b](/d)**", "**[a *b* c](/d)**",
        "**x** [**a** b](/d) **y**", "**x** *[y **a**](/d)*", "**[a *b* *c*](/d)**", "[**a** ![b](/c) *d*](/e)", "[a `]` b](/d)", "[a <b>c</b>](/d)", "[a ~~b~~](/d)", "[a **(b)**](/d) [*c* d](/e)",
    ])
    func formatsInLink(markdown: String) {
        #expect(Self.markdown(of: markdown, after: []) == markdown)
    }

    /// Whoever reads "[`a]: b`](/c)" in front of another line takes it for the address of a link somewhere else.
    @Test("Code in a link at the start of a text does not make the link go away")
    func definitionInLink() {
        var text = AttributedString("a]: b")
        text.inlinePresentationIntent = .code
        text.link = URL(string: "/c")
        #expect(MarkdownText(text + AttributedString("\nd")).text == "[a\\]: b](/c)\nd")
        #expect(MarkdownText(AttributedString("d ") + text).text == "d [`a]: b`](/c)")
    }

    @Test("A link stays in one piece when the user gives a format to a part of it")
    func formatsPartOfLink() throws {
        var (text, pictures) = TextEditor.richText(of: "See [a b c](/d).")
        let old = text
        for (word, intent) in [("b", InlinePresentationIntent.stronglyEmphasized), ("c", .code)] {
            text[try #require(text.range(of: word))].inlinePresentationIntent = intent
        }
        pictures.follow(from: old, to: text)
        #expect(MarkdownText(text, pictures: pictures).text == "See [a **b** `c`](/d).")
    }

    @Test("Links and pictures keep their titles", arguments: [
        ([], #"[Terms](/terms "Valid from May")"#), ([], "![A map](/map.png 'Our shop')"), ([], "[a](/b (c)) ![](/d (e))"),
        ([], #"[![a](/b "c")![](/d)](/e "f")"#), ([], #"[a](/b "c \" d")"#), ([], #"[a **b** `c`](/d "*e* `f`")"#), ([], #"[a](/b "c")[d](/b)[e](/b "f")"#),
        ([], #"[a](/b_(c) "d")"#), ([], #"[a](/b) "c")"#), ([], "[a](/b \"c\nd\")"), ([], #"![a](/b "c")![a](/b "d")![a](/b)"#),
        ([.types("x", in: 0..<0)], #"x[ab](/c "d")"#), ([.types("x", in: 1..<1)], #"![axb](/c "d")"#),
        ([.cuts(0..<2), .pastes(in: 2..<2)], #" c![ab](/d "e")"#), ([.cuts(0..<2), .pastes(in: 2..<2)], #" c[ab](/d "e")"#),
    ] as [([UserEdit], String)])
    func titles(edits: [UserEdit], expected: String) {
        let old = switch edits.first {
        case .types: expected.replacing("x", with: "")
        case .cuts: String(expected.dropFirst(2)) + " c"
        default: expected
        }
        #expect(Self.markdown(of: old, after: edits) == expected)
    }

    @Test("Equal pictures next to each other stay as many as they are", arguments: [
        ("![star](/x)![star](/x)![star](/x)", [], "![star](/x)![star](/x)![star](/x)"), ("![](/x)![](/x)", [], "![](/x)![](/x)"),
        ("![a](/x)![](/x)![b](/x)", [], "![a](/x)![](/x)![b](/x)"), ("[![a](/x)![a](/x)](/y)", [], "[![a](/x)![a](/x)](/y)"),
        ("[![](/x)![](/x)](/y)", [], "[![](/x)![](/x)](/y)"), ("![a\nb](/x)![c](/x)", [], "![a\nb](/x)![c](/x)"),
        ("![ab~](/x)", [], "![ab\\~](/x)"),
        ("![a](/x)![b](/x)", [.types("x", in: 2..<2)], "![a](/x)![b](/x)x"), ("![a](/x)![b](/x)", [.types("x", in: 1..<1)], "![a](/x)x![b](/x)"),
        ("![ab](/x)![cd](/x)", [.types("x", in: 3..<3)], "![ab](/x)![cxd](/x)"), ("![ab](/x)![cd](/x)", [.types("", in: 2..<4)], "![ab](/x)"),
    ] as [(String, [UserEdit], String)])
    func equalPictures(markdown: String, edits: [UserEdit], expected: String) {
        #expect(Self.markdown(of: markdown, after: edits) == expected)
    }

    private static func markdown(of markdown: String, after edits: [UserEdit]) -> String {
        var (text, pictures) = TextEditor.richText(of: markdown), clipboard = AttributedString()
        for edit in edits { edit.change(&text, with: &pictures, clipboard: &clipboard) }
        return MarkdownText(text, pictures: pictures).text
    }

    @Test("After any edits, all characters come back, and no picture is in the words of another", arguments: 0..<20)
    func manyEdits(group: Int) {
        for number in group * 15..<(group + 1) * 15 {
            var generator = Generator(state: UInt64(number)), clipboard = AttributedString("*x*"), edits: [UserEdit] = []
            var text = TextEditor.attributedString(fromMarkdown: "a ![b c](d)![e](f) g **![h i](d)** ![](j) k"), pictures = MarkdownPictures(in: text)
            for _ in 0..<12 {
                let count = text.unicodeScalars.count, start = Int.random(in: 0...count, using: &generator)
                let range = start..<Int.random(in: start...min(start + 6, count), using: &generator)
                let edit = [.types("x", in: range), .types("", in: range), .types("]*", in: start..<start), .copies(range), .cuts(range), .pastes(in: range)]
                    .randomElement(using: &generator) ?? UserEdit.copies(range)
                edits.append(edit)
                edit.change(&text, with: &pictures, clipboard: &clipboard)
                let markdown = MarkdownText(text, pictures: pictures).text, words = pictures.all.map(\.words)
                guard String(TextEditor.attributedString(fromMarkdown: markdown).characters) == String(text.characters),
                      zip(words, words.dropFirst()).allSatisfy({ $0.upperBound <= $1.lowerBound }) else {
                    Issue.record("Number \(number): \(edits) gives \(markdown.debugDescription), with pictures at \(words)")
                    return
                }
            }
        }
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

    /// What the user does. Positions count Unicode scalars.
    enum UserEdit {
        case types(String, in: Range<Int>), copies(Range<Int>), cuts(Range<Int>), pastes(in: Range<Int>)

        func change(_ text: inout AttributedString, with pictures: inout MarkdownPictures, clipboard: inout AttributedString) {
            let old = text
            func range(_ positions: Range<Int>) -> Range<AttributedString.Index> {
                let start = old.index(old.startIndex, offsetByUnicodeScalars: positions.lowerBound)
                return start..<old.index(start, offsetByUnicodeScalars: positions.count)
            }
            switch self {
            case .types(let new, let positions): text.replaceSubrange(range(positions), with: AttributedString(new))
            case .copies(let positions): clipboard = AttributedString(old[range(positions)])
            case .cuts(let positions):
                clipboard = AttributedString(old[range(positions)])
                text.removeSubrange(range(positions))
            case .pastes(let positions): text.replaceSubrange(range(positions), with: clipboard)
            }
            pictures.follow(from: old, to: text)
        }
    }

    struct Formats: OptionSet, Hashable {
        let rawValue: Int
        static let bold = Self(rawValue: 1), italic = Self(rawValue: 2), strikethrough = Self(rawValue: 4)
        static let code = Self(rawValue: 8), link = Self(rawValue: 16), otherLink = Self(rawValue: 32), picture = Self(rawValue: 64)
    }

    typealias Part = (text: String, formats: Formats)

    private static let title = #""a \"*b* _c_\" `d` ~~ <e> &amp; [f](g)""#

    private static func text(of parts: [Part]) -> AttributedString {
        parts.enumerated().reduce(into: AttributedString()) { result, element in
            let (index, part) = element
            var text = AttributedString(part.text), intent = InlinePresentationIntent()
            if part.formats.contains(.bold) { intent.insert(.stronglyEmphasized) }
            if part.formats.contains(.italic) { intent.insert(.emphasized) }
            if part.formats.contains(.strikethrough) { intent.insert(.strikethrough) }
            if part.formats.contains(.code) { intent.insert(.code) }
            if !intent.isEmpty { text.inlinePresentationIntent = intent }
            if part.formats.contains(.link) { text.link = URL(string: "https://fyre.dev/a_(b)") }
            if part.formats.contains(.otherLink) {
                text.link = URL(string: "/x?a=1&lt;=2)")
                text[MarkdownAddress.LinkTitle.self] = title
            }
            if part.formats.contains(.picture) {
                text.imageURL = URL(string: "/\(index).png")
                if index.isMultiple(of: 2) { text[MarkdownAddress.PictureTitle.self] = title }
            }
            result += text
        }
    }

    /// A character, and what the user sees of its formats. A space shows none, and Foundation finds no code in a picture.
    struct Sign: Equatable {
        let character: Unicode.Scalar
        var intent: UInt = 0
        var link: MarkdownAddress?
        var picture: MarkdownAddress?
    }

    private static func opened(_ markdown: String) -> [Sign] { characters(of: TextEditor.attributedString(fromMarkdown: markdown)) }

    private static func characters(of text: AttributedString) -> [Sign] {
        text.runs.flatMap { run in
            text[run.range].unicodeScalars.map { character in
                guard !character.properties.isWhitespace else { return Sign(character: character) }
                let seen: InlinePresentationIntent = run.imageURL == nil ? [.code] : []
                let intent = (run.inlinePresentationIntent ?? []).intersection(seen.union([.stronglyEmphasized, .emphasized, .strikethrough]))
                return Sign(
                    character: character, intent: intent.rawValue,
                    link: run.link.map { MarkdownAddress(url: $0, title: run[MarkdownAddress.LinkTitle.self]) },
                    picture: run.imageURL.map { MarkdownAddress(url: $0, title: run[MarkdownAddress.PictureTitle.self]) }
                )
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
        var parts: [Part] = (0..<Int.random(in: 1...6, using: &generator)).map { _ in
            let text = (0..<Int.random(in: 1...5, using: &generator)).map { _ in
                let kind = [signs, signs, letters, letters, spaces].randomElement(using: &generator)!
                return kind.randomElement(using: &generator)!
            }.joined()
            var formats = Bool.random(using: &generator) ? Formats(rawValue: Int.random(in: 0..<128, using: &generator)) : []
            if formats.contains(.link) { formats.remove(.otherLink) }
            return (text, formats)
        }
        // What code can lose there is in `definitionInLink`.
        for index in parts.indices.prefix(while: { !parts[$0].formats.isDisjoint(with: [.link, .otherLink]) }) { parts[index].formats.remove(.code) }
        return parts
    }
}
#endif
