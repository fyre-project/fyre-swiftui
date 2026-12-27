import SwiftUI

/// Reads what an attribute says in plain words, such as `leading`, or `horizontal,vertical`.
///
/// An attribute holds data, which a server or a script fills in. So it never holds Swift, such as `.leading` or `[.horizontal, .vertical]`. That stands in a style.
protocol PlainWords: ParseStrategy, Sendable where ParseInput == String {
    /// What the attribute can say. The author of the page reads that if it says something else.
    static var expected: String { get }
}

enum PlainWordsError: Error { case unknown }

extension String {
    /// The word without the white space around it.
    var word: String { trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The words between the commas. A comma in parentheses is a part of its word, as in `rgb(255, 0, 0)`.
    var words: [String] {
        var words = [""], depth = 0
        for character in self {
            switch character {
            case "(": depth += 1
            case ")": depth -= 1
            case "," where depth == 0:
                words.append("")
                continue
            default: break
            }
            words[words.count - 1].append(character)
        }
        return words.map(\.word)
    }
}
