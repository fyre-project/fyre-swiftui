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
        var link: MarkdownAddress?
        /// Foundation finds no marks in the words of a picture, so they go around it.
        var picture: MarkdownAddress?
        var isCode = false
        /// HTML that the page has written into its Markdown.
        var isHTML = false
    }

    /// A part of one line with one style. The marks only go around words.
    private struct Piece {
        var range: Range<Int>
        var style: Style
        var isWord = true
        /// The formats whose marks are not inside of a link: what all words of the link have.
        var aroundLink: Formats = []
    }

    private(set) var text = ""
    /// Where the Markdown has each character of the rich text, with what protects it.
    private var places: [Range<Int>] = []

    /// Without `pictures`, the text has to be as it came from the page.
    init(_ attributed: AttributedString, pictures: MarkdownPictures? = nil, fontContext: Font.Context? = nil) {
        let characters = Array(attributed.unicodeScalars)
        let runs = Self.runs(of: attributed, pictures: (pictures ?? MarkdownPictures(in: attributed)).all, fontContext: fontContext)
        let pieces = Self.pieces(of: runs, in: characters)
        var signs = MarkdownSigns(), open: [(format: Formats, mark: String)] = [], link: MarkdownAddress?
        /// How many of the open marks are around the link, and not inside of it.
        var outside = 0
        func close(allBut formats: Formats) {
            while open.contains(where: { !formats.contains($0.format) }) { signs.close(open.removeLast().mark) }
        }
        func openMarks(for formats: Formats, at index: Int) {
            for (format, mark) in Formats.marks where formats.contains(format) && !open.contains(where: { $0.format == format }) {
                let mark = format == .italic && Self.touchesOtherEmphasis(at: index, in: pieces) ? "_" : mark
                signs.open(mark)
                open.append((format, mark))
            }
        }
        func closeLink() {
            guard let address = link else { return }
            while open.count > outside { signs.close(open.removeLast().mark) }
            signs.closeLink(to: address)
            link = nil
        }
        for (index, piece) in pieces.enumerated() {
            let formats = piece.style.formats
            if link != piece.style.link { closeLink() }
            if link == nil, let address = piece.style.link {
                close(allBut: piece.aroundLink)
                openMarks(for: piece.aroundLink, at: index)
                signs.openLink()
                (link, outside) = (address, open.count)
            }
            close(allBut: formats)
            if piece.isWord { openMarks(for: formats, at: index) }
            if let picture = piece.style.picture {
                signs.openLink(isPicture: true)
                signs.append(wordsOfPicture: characters[piece.range])
                signs.closeLink(to: picture)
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

    private static func runs(
        of attributed: AttributedString, pictures: [MarkdownPictures.Picture], fontContext: Font.Context?
    ) -> [Piece] {
        var runs: [Piece] = [], start = 0
        for run in attributed.runs {
            let end = start + attributed[run.range].unicodeScalars.count, style = style(of: run, fontContext: fontContext)
            if let last = runs.last, last.style == style {
                runs[runs.count - 1].range = last.range.lowerBound..<end
            } else {
                runs.append(Piece(range: start..<end, style: style))
            }
            start = end
        }
        for picture in pictures {
            // Foundation finds no formats in the words, so all of them get those of the first letter.
            guard var style = runs.first(where: { $0.range.contains(picture.words.lowerBound) })?.style else { continue }
            style.picture = picture.address
            let others = [0..<picture.words.lowerBound, picture.words.upperBound..<start]
            runs = runs.flatMap { run in others.map { Piece(range: run.range.clamped(to: $0), style: run.style) } }.filter { !$0.range.isEmpty }
            runs.append(Piece(range: picture.words, style: style))
        }
        return runs.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    private static func style(of run: AttributedString.Runs.Run, fontContext: Font.Context?) -> Style {
        var intent = run.inlinePresentationIntent ?? []
        if #available(iOS 26.0, macOS 26.0, tvOS 26.0, watchOS 26.0, visionOS 26.0, *), let font = run.font, let fontContext {
            intent.formUnion(InlinePresentationIntent(font, in: fontContext))
        }
        let link = run.link.map { MarkdownAddress(url: $0, title: run[MarkdownAddress.LinkTitle.self]) }
        var style = Style(link: link, isCode: intent.contains(.code), isHTML: intent.contains(.inlineHTML))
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
        // The spaces between two words are only in a link if both words are, and only have the formats that all of them have.
        let words = pieces.indices.filter { pieces[$0].isWord }, gaps = zip(words, words.dropFirst()).filter { $0 + 1 < $1 }
        let styles = gaps.map { start, end in
            let around = pieces[start...end], link = pieces[start].style.link
            return Style(
                formats: around.reduce(pieces[start].style.formats) { $0.intersection($1.style.formats) },
                link: around.allSatisfy { $0.style.link == link } ? link : nil
            )
        }
        for index in pieces.indices where !pieces[index].isWord { pieces[index].style = Style() }
        for ((start, end), style) in zip(gaps, styles) { for index in start + 1..<end { pieces[index].style = style } }

        var start = 0
        while start < pieces.count {
            let link = pieces[start].style.link, end = pieces[start...].firstIndex { $0.style.link != link } ?? pieces.count
            let common = pieces[start..<end].filter(\.isWord).reduce(pieces[start].style.formats) { $0.intersection($1.style.formats) }
            for index in start..<end {
                pieces[index].aroundLink = link == nil ? pieces[index].style.formats : common
                pieces[index].style.formats.formUnion(pieces[index].aroundLink)
            }
            start = end
        }
        // The marks of a format that ends or starts inside of a link are inside, too. So they do not go around the spaces next to it.
        for (start, end) in gaps where pieces[start + 1].style.link == nil {
            let formats = pieces[start].aroundLink.intersection(pieces[end].aroundLink)
            for index in start + 1..<end { pieces[index].style.formats.formIntersection(formats) }
        }
        // At the start of a text, "[`a]: b`](c)" is the address for a link somewhere else, and code can have no backslash. So it is no code there.
        if let first = pieces.first, let link = first.style.link, first.aroundLink.isEmpty {
            for index in pieces.indices.prefix(while: { pieces[$0].style.link == link }) where pieces[index].style.isCode {
                pieces[index].style.isCode = !zip(characters[pieces[index].range], characters[pieces[index].range].dropFirst()).contains { $0 == "]" && $1 == ":" }
            }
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
