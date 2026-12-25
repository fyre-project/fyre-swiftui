//
//  MarkdownText.swift
//  FyreSwiftUI
//

import SwiftUI

/// The Markdown of a rich text, and where each of its characters is in there. All positions count in UTF-16.
struct MarkdownText {
    /// The formats with a mark at both ends. The first one is the outermost.
    private struct Formats: OptionSet {
        let rawValue: UInt8

        static let strikethrough = Self(rawValue: 1), bold = Self(rawValue: 2), italic = Self(rawValue: 4)
        static let emphasis: Self = [.bold, .italic]
        static let marks: [(format: Self, mark: String)] = [(.strikethrough, "~~"), (.bold, "**"), (.italic, "*")]
    }

    private struct Style: Equatable {
        var formats: Formats = []
        /// Foundation finds no marks in a link or a picture, so they go around it.
        var link: URL?
        var picture: MarkdownPicture?
        var isCode = false
        /// HTML that the page has written into its Markdown.
        var isHTML = false
    }

    /// A part of one line with one style. The marks only go around words.
    private struct Piece {
        var range: Range<Int>
        var style: Style
        var isWord = true
    }

    private(set) var text = ""
    /// Where the Markdown has each character of the rich text, with what protects it.
    private var places: [Range<Int>] = []

    init(_ attributed: AttributedString, fontContext: Font.Context? = nil) {
        let characters = Array(attributed.unicodeScalars), pieces = Self.pieces(of: Self.runs(of: attributed, fontContext: fontContext), in: characters)
        var signs = MarkdownSigns(), open: [(format: Formats, mark: String)] = [], link: URL?
        func closeLink() {
            if let address = link { signs.closeLink(to: address) }
            link = nil
        }
        for (index, piece) in pieces.enumerated() {
            let (formats, known) = (piece.style.formats, open.reduce(into: Formats()) { $0.formUnion($1.format) })
            if link != piece.style.link || !known.isSubset(of: formats) || piece.isWord && known != formats { closeLink() }
            while open.contains(where: { !formats.contains($0.format) }) { signs.close(open.removeLast().mark) }
            if piece.isWord {
                for (format, mark) in Formats.marks where formats.contains(format) && !open.contains(where: { $0.format == format }) {
                    let mark = format == .italic && Self.touchesOtherEmphasis(at: index, in: pieces) ? "_" : mark
                    signs.open(mark)
                    open.append((format, mark))
                }
            }
            if link == nil, let address = piece.style.link {
                signs.openLink()
                link = address
            }
            if let picture = piece.style.picture {
                signs.openLink(isPicture: true)
                signs.append(wordsOfPicture: characters[piece.range])
                signs.closeLink(to: picture.url)
            } else if piece.style.isCode {
                signs.append(code: characters[piece.range])
            } else {
                signs.append(characters[piece.range], isHTML: piece.style.isHTML)
            }
        }
        closeLink()
        while let last = open.popLast() { signs.close(last.mark) }
        (text, places) = signs.written()
    }

    private static func runs(of attributed: AttributedString, fontContext: Font.Context?) -> [Piece] {
        var runs: [Piece] = [], start = 0
        var pictures: Set<MarkdownPicture> = []
        // The last picture, and how many letters of its words have not come yet.
        var last: (picture: MarkdownPicture, run: Int, missing: Int)?
        for run in attributed.runs {
            let text = attributed[run.range], end = start + text.unicodeScalars.count
            defer { start = end }
            var style = style(of: run, fontContext: fontContext)
            if let picture = style.picture {
                let count = text.characters.count
                if let known = last, known.picture == picture, count <= known.missing {
                    // The user has typed something between two parts of the words.
                    runs[known.run].range = runs[known.run].range.lowerBound..<end
                    runs.removeSubrange((known.run + 1)...)
                    last?.missing -= count
                    continue
                }
                if pictures.insert(picture).inserted || count == picture.length {
                    last = (picture, runs.count, picture.length - count)
                } else {
                    // The user has copied some letters of the words.
                    style.picture = nil
                }
            }
            if style.picture == nil, let before = runs.last, before.style == style {
                runs[runs.count - 1].range = before.range.lowerBound..<end
            } else {
                runs.append(Piece(range: start..<end, style: style))
            }
        }
        return runs
    }

    private static func style(of run: AttributedString.Runs.Run, fontContext: Font.Context?) -> Style {
        var intent = run.inlinePresentationIntent ?? []
        if #available(iOS 26.0, macOS 26.0, tvOS 26.0, watchOS 26.0, visionOS 26.0, *), let font = run.font, let fontContext {
            intent.formUnion(InlinePresentationIntent(font, in: fontContext))
        }
        // The marks of code cannot go around a link.
        var style = Style(link: run.link, isCode: intent.contains(.code) && run.link == nil, isHTML: intent.contains(.inlineHTML))
        style.picture = run[MarkdownPicture.Attribute.self]
        if intent.contains(.strikethrough) || run.strikethroughStyle != nil { style.formats.insert(.strikethrough) }
        if intent.contains(.stronglyEmphasized) { style.formats.insert(.bold) }
        if intent.contains(.emphasized) { style.formats.insert(.italic) }
        return style
    }

    private static func pieces(of runs: [Piece], in characters: [Unicode.Scalar]) -> [Piece] {
        var pieces: [Piece] = []
        func append(_ range: Range<Int>, _ style: Style, isWord: Bool) {
            if !range.isEmpty { pieces.append(Piece(range: range, style: style, isWord: isWord)) }
        }
        for run in runs {
            guard run.style.picture == nil else { append(run.range, run.style, isWord: true); continue }
            var index = run.range.lowerBound
            while index < run.range.upperBound {
                let line = characters[index..<run.range.upperBound].prefix { !$0.isLineBreak }
                var start = line.firstIndex { !$0.isSpace } ?? line.endIndex
                var end = line.lastIndex { !$0.isSpace }.map { $0 + 1 } ?? start
                // The spaces at the start of a line of code are a part of it.
                if run.style.isCode, start < end { (start, end) = (line.startIndex, line.endIndex) }
                append(line.startIndex..<start, run.style, isWord: false)
                append(start..<end, run.style, isWord: true)
                append(end..<line.endIndex, run.style, isWord: false)
                index = min(line.endIndex + 1, run.range.upperBound)
                append(line.endIndex..<index, Style(), isWord: false)
            }
        }
        // The spaces between two words only have the formats that all of them have.
        var start = 0
        while start < pieces.count {
            let end = pieces[start...].dropFirst().firstIndex(where: \.isWord) ?? pieces.count
            var formats: Formats = []
            if pieces[start].isWord, end < pieces.count {
                formats = pieces[start...end].reduce(pieces[start].style.formats) { $0.intersection($1.style.formats) }
            }
            for index in start..<end where !pieces[index].isWord { pieces[index].style = Style(formats: formats) }
            start = end
        }
        return pieces
    }

    /// Whether an italic text that starts here touches a text with another emphasis. The stars of both would mix.
    private static func touchesOtherEmphasis(at start: Int, in pieces: [Piece]) -> Bool {
        let end = pieces[start...].firstIndex { !$0.style.formats.contains(.italic) } ?? pieces.count
        return (max(start, 1)..<min(end + 1, pieces.count)).contains { index in
            let (before, after) = (pieces[index - 1], pieces[index])
            let (one, other) = (before.style.formats.intersection(.emphasis), after.style.formats.intersection(.emphasis))
            return before.isWord && after.isWord && one != other && !one.isEmpty && !other.isEmpty
        }
    }

    /// Where the Markdown has these characters of the rich text. The end is in front of the marks that follow.
    func positions(of characters: Range<Int>) -> Range<Int> {
        let start = characters.lowerBound < places.count ? places[characters.lowerBound].lowerBound : text.utf16.count
        return start..<(characters.isEmpty ? start : max(start, places[characters.upperBound - 1].upperBound))
    }

    /// Which characters of the rich text are at these positions of the Markdown.
    func characters(at range: Range<Int>) -> Range<Int> {
        func character(at position: Int) -> Int { places.firstIndex { $0.lowerBound >= position } ?? places.count }
        return character(at: range.lowerBound)..<character(at: range.upperBound)
    }
}
