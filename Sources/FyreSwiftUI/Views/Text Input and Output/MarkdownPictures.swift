//
//  MarkdownPictures.swift
//  FyreSwiftUI
//

import Foundation

/// The words of a rich text that describe a picture. SwiftUI's editor shows them like all others, so this follows each edit.
struct MarkdownPictures {
    struct Picture: Equatable {
        let url: URL
        /// Where the words are, counted in Unicode scalars.
        var words: Range<Int>
    }

    /// SwiftUI keeps the `imageURL` of a letter, also when the user moves it, and gives none to a letter that the user types.
    private struct Letter: Equatable {
        let scalar: Unicode.Scalar
        let url: URL?
    }

    private(set) var all: [Picture] = []
    /// The words that the user has deleted. They can come back with a paste, or when the user undoes that.
    private var deleted: [[Letter]] = []

    /// In here, equal pictures next to each other are one. ``read(_:)`` tells them apart.
    init(in text: AttributedString) {
        var start = 0
        // The same picture can be in two links.
        for (url, _, range) in text.runs[\.imageURL, \.link] {
            let end = start + text[range].unicodeScalars.count
            if let url { all.append(Picture(url: url, words: start..<end)) }
            start = end
        }
    }

    mutating func follow(from old: AttributedString, to new: AttributedString) {
        guard !all.isEmpty || !deleted.isEmpty else { return }
        let (before, after) = (Self.letters(of: old), Self.letters(of: new))
        let start = zip(before, after).prefix { $0 == $1 }.count
        let rest = zip(before[start...].reversed(), after[start...].reversed()).prefix { $0 == $1 }.count
        let (removed, added) = (start..<before.count - rest, start..<after.count - rest)
        let shift = added.upperBound - removed.upperBound

        let known = all.map { picture in before[picture.words].filter { $0.url == picture.url } }
        var isInWords = false
        for index in all.indices {
            let words = all[index].words
            // What the user types inside of the words belongs to them, also in the place of some of them.
            let isInside = removed.isEmpty
                ? words.lowerBound < start && start < words.upperBound
                : words != removed && words.clamped(to: removed) == removed
            if isInside {
                all[index].words = words.lowerBound..<words.upperBound + shift
                isInWords = true
            } else if words.lowerBound < start {
                all[index].words = words.lowerBound..<min(words.upperBound, start)
            } else {
                all[index].words = max(words.lowerBound, removed.upperBound) + shift..<max(words.upperBound, removed.upperBound) + shift
            }
        }
        let isGone = all.map(\.words.isEmpty)
        if !isInWords { addPasted(in: added, of: after, known: known + deleted) }
        deleted += zip(known, isGone).filter(\.1).map(\.0)
        all = all.filter { !$0.words.isEmpty }.sorted { $0.words.lowerBound < $1.words.lowerBound }
    }

    /// Letters from the clipboard are a picture if they are all of its words, or if the picture is from another text. Only some of its words
    /// are a text like any other.
    private mutating func addPasted(in added: Range<Int>, of letters: [Letter], known: [[Letter]]) {
        var index = added.lowerBound
        while index < added.upperBound {
            guard let url = letters[index].url else { index += 1; continue }
            // Between them can be what the user has typed there before.
            let places = (index..<added.upperBound).filter { letters[$0].url == url }
            let words = known.filter { $0.count <= places.count && zip($0, places).allSatisfy { $0 == letters[$1] } }.max { $0.count < $1.count }
            if let words, !words.isEmpty {
                let end = places[words.count - 1] + 1
                all.append(Picture(url: url, words: index..<end))
                index = end
            } else {
                let end = (index..<added.upperBound).first { letters[$0].url != url } ?? added.upperBound
                if let next = all.firstIndex(where: { $0.url == url && ($0.words.upperBound == index || $0.words.lowerBound == end) }) {
                    // The user has undone something, and the last letters of the words are back, or the first ones.
                    all[next].words = min(all[next].words.lowerBound, index)..<max(all[next].words.upperBound, end)
                } else if !all.contains(where: { $0.url == url }), !known.contains(where: { $0.first?.url == url }) {
                    all.append(Picture(url: url, words: index..<end))
                }
                index = end
            }
        }
    }

    private static func letters(of text: AttributedString) -> [Letter] {
        text.runs[\.imageURL].flatMap { url, range in text[range].unicodeScalars.map { Letter(scalar: $0, url: url) } }
    }
}

// MARK: - Reading

extension MarkdownPictures {
    /// The rich text of some Markdown, as Foundation reads it, and its pictures. Of a link, Foundation only says which words it has, so this also
    /// looks for the pictures and formats in there.
    static func read(_ markdown: String) throws -> (text: AttributedString, pictures: MarkdownPictures) {
        // Foundation counts such a line break as one sign when it says where something is.
        let markdown = markdown.replacing("\r\n", with: "\n")
        // It leaves out a link without words, also if there is a picture in it. With this sign it does not. Outside of a link, it gives the same
        // one to a picture without words.
        let signed = markdown.replacing("[![](", with: "[![\u{fffc}](")
        let read = try readLinks(in: signed)
        // In code, everybody would see the sign.
        guard signed != markdown, read.text.runs[\.imageURL].contains(where: { $0 == nil && read.text[$1].characters.contains("\u{fffc}") })
        else { return read }
        return try readLinks(in: markdown)
    }

    private static func readLinks(in markdown: String) throws -> (text: AttributedString, pictures: MarkdownPictures) {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace, appliesSourcePositionAttributes: markdown.contains("](")
        )
        let read = try AttributedString(markdown: markdown, options: options)
        guard options.appliesSourcePositionAttributes else { return (read, MarkdownPictures(in: read)) }
        func letters(of text: AttributedString) -> [Character] { text.characters.filter { !$0.isWhitespace && $0 != "\u{fffc}" } }
        // If there is code at an end of a link, the place leaves out its marks.
        func withMarksOfCode(_ place: Range<String.Index>) -> Range<String.Index> {
            let start = markdown[..<place.lowerBound].reversed().prefix { $0 == "`" }.count
            return markdown.index(place.lowerBound, offsetBy: -start)..<(markdown[place.upperBound...].firstIndex { $0 != "`" } ?? place.upperBound)
        }
        var text = AttributedString(), pictures = MarkdownPictures(in: text), start = 0
        for (link, place, range) in read.runs[\.link, \.markdownSourcePosition] {
            var words = AttributedString(read[range]), source = words
            // What is between the brackets of a link is Markdown, too. With HTML, it can have the same letters.
            if link != nil, let place = place.flatMap({ Range($0, in: markdown) }).map(withMarksOfCode),
               markdown[place].contains("<") || markdown[place] != String(words.characters) {
                let inside = try AttributedString(markdown: String(markdown[place]), options: options)
                if letters(of: inside) == letters(of: words), let attributes = words.runs.first?.attributes {
                    (words, source) = (inside, inside)
                    words.setAttributes(attributes)
                    for (picture, intent, range) in inside.runs[\.imageURL, \.inlinePresentationIntent] {
                        words[range].imageURL = picture
                        if let intent { words[range].inlinePresentationIntent = intent.union(attributes.inlinePresentationIntent ?? []) }
                    }
                }
            }
            for (url, _, range) in source.runs[\.imageURL, \.markdownSourcePosition] {
                let letters = source[range].unicodeScalars, end = start + letters.count
                // The place keeps pictures with words apart. Those without words have none, and are a single sign each.
                let isWithoutWords = letters.allSatisfy { $0 == "\u{fffc}" }
                if let url { pictures.all += (isWithoutWords ? (start..<end).map { $0..<$0 + 1 } : [start..<end]).map { Picture(url: url, words: $0) } }
                start = end
            }
            text += words
        }
        text.markdownSourcePosition = nil
        return (text, pictures)
    }
}
