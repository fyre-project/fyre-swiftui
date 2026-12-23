//
//  MarkdownText.swift
//  FyreSwiftUI
//

import SwiftUI

/// The Markdown of a rich text, and where each of its characters is in there. All positions count in UTF-16.
struct MarkdownText {
    private struct Style: Equatable {
        var isBold = false
        var isItalic = false
        var isCode = false
        var isStrikethrough = false
        var link: URL?
    }

    private(set) var text = ""
    /// The position in `text` of each character of the rich text.
    private var positions: [Int] = []

    init(_ attributed: AttributedString, fontContext: Font.Context? = nil) {
        var segments: [(text: String, style: Style)] = []
        for run in attributed.runs {
            let runText = String(attributed[run.range].characters)
            guard !runText.isEmpty else { continue }

            let intent = run.inlinePresentationIntent ?? []
            var style = Style(
                isBold: intent.contains(.stronglyEmphasized),
                isItalic: intent.contains(.emphasized),
                isCode: intent.contains(.code),
                isStrikethrough: intent.contains(.strikethrough) || run.strikethroughStyle != nil,
                link: run.link
            )

            if #available(iOS 26.0, macOS 26.0, tvOS 26.0, watchOS 26.0, visionOS 26.0, *),
               let font = run.font,
               let fontContext
            {
                let resolved = font.resolve(in: fontContext)
                if resolved.isBold { style.isBold = true }
                if resolved.isItalic { style.isItalic = true }
                if resolved.isMonospaced { style.isCode = true }
            }

            if let lastIndex = segments.indices.last, segments[lastIndex].style == style {
                segments[lastIndex].text.append(runText)
            } else {
                segments.append((text: runText, style: style))
            }
        }
        for segment in segments {
            for (index, line) in segment.text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                if index > 0 { append("\n") }
                append(line: line, style: segment.style)
            }
        }
    }

    /// Where the Markdown has these characters of the rich text. The end is in front of the marks that follow.
    func positions(of characters: Range<Int>) -> Range<Int> {
        let start = position(of: characters.lowerBound)
        return start..<(characters.isEmpty ? start : max(start, position(of: characters.upperBound - 1) + 1))
    }

    /// Which characters of the rich text are at these positions of the Markdown.
    func characters(at range: Range<Int>) -> Range<Int> {
        func character(at position: Int) -> Int { positions.firstIndex { $0 >= position } ?? positions.count }
        return character(at: range.lowerBound)..<character(at: range.upperBound)
    }

    private func position(of character: Int) -> Int {
        character < positions.count ? positions[character] : text.utf16.count
    }

    /// Adds characters of the rich text.
    private mutating func append(_ characters: some StringProtocol) {
        let start = text.utf16.count
        positions += start..<start + characters.utf16.count
        text += characters
    }

    /// Adds a line with the marks of its style, which do not go around spaces.
    private mutating func append(line: Substring, style: Style) {
        func isSpace(_ scalar: Unicode.Scalar) -> Bool { scalar == " " || scalar == "\t" }
        let scalars = line.unicodeScalars
        guard style != Style(), let start = scalars.firstIndex(where: { !isSpace($0) }),
              let last = scalars.lastIndex(where: { !isSpace($0) }) else { return append(line) }
        let end = scalars.index(after: last)
        let (opening, closing) = Self.marks(of: style, around: String(scalars[start..<end]))
        append(String(scalars[..<start]))
        text += opening
        append(String(scalars[start..<end]))
        text += closing
        append(String(scalars[end...]))
    }

    private static func marks(of style: Style, around text: String) -> (String, String) {
        var (opening, closing) = ("", "")
        if style.isCode {
            let mark = text.contains("`") ? "``" : "`"
            let space = text.hasPrefix("`") || text.hasSuffix("`") ? " " : ""
            (opening, closing) = (mark + space, space + mark)
        }
        let emphasis = (style.isBold ? "**" : "") + (style.isItalic ? "*" : "")
        let strike = style.isStrikethrough ? "~~" : ""
        (opening, closing) = (strike + emphasis + opening, closing + emphasis + strike)
        if let link = style.link {
            (opening, closing) = ("[" + opening, closing + "](\(link.absoluteString))")
        }
        return (opening, closing)
    }
}
