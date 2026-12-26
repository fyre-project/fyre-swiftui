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

    init(in text: AttributedString) {
        var start = 0
        for (url, range) in text.runs[\.imageURL] {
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
