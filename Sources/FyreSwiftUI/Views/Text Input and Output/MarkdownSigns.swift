//
//  MarkdownSigns.swift
//  FyreSwiftUI
//

import Foundation

/// The characters of a Markdown text before it is written. What the user has typed must not turn into a mark, and a mark must not
/// turn into text. Foundation follows the rules of CommonMark for this, with some of GitHub's and some of its own.
struct MarkdownSigns {
    private struct Sign {
        /// A character of the user, one of code or HTML, where nothing has a meaning, one that stands for a picture without words, or a
        /// mark of the client.
        enum Role { case text, verbatim, picture, opening, closing, other }

        let scalar: Unicode.Scalar
        let role: Role
        /// The marks around a character of the user.
        var around: Marks = []
        /// It gets a backslash.
        var isEscaped = false
        /// It is a letter that is written as a number, such as `&#97;`, because a mark next to it would not count otherwise.
        var isNumber = false

        var isMark: Bool { role == .opening || role == .closing || role == .other }
    }

    private struct Marks: OptionSet {
        let rawValue: UInt8

        static let star = Self(rawValue: 1), underscore = Self(rawValue: 2), tilde = Self(rawValue: 4), link = Self(rawValue: 8)

        init(rawValue: UInt8) { self.rawValue = rawValue }

        init(_ scalar: Unicode.Scalar) {
            self = switch scalar {
            case "*": .star
            case "_": .underscore
            case "~": .tilde
            case "[": .link
            default: []
            }
        }
    }

    /// The same sign several times next to each other, all from the user or all from marks of one kind.
    private typealias Row = Range<Int>

    private var signs: [Sign] = []
    /// The first sign of each mark that is still open.
    private var openMarks: [Unicode.Scalar] = []

    // MARK: - What comes in

    /// Starts a format with a mark such as `**`.
    mutating func open(_ mark: String) {
        append(mark.unicodeScalars, as: .opening)
        openMarks += mark.unicodeScalars.prefix(1)
    }

    mutating func close(_ mark: String) {
        append(mark.unicodeScalars, as: .closing)
        openMarks.removeLast()
    }

    mutating func openLink(isPicture: Bool = false) {
        append(isPicture ? ["!", "["] : ["["], as: .other)
        openMarks.append("[")
    }

    /// Ends a link or a picture.
    mutating func closeLink(to address: MarkdownAddress) {
        var text = address.url.absoluteString.replacing(/&(?=#?\w+;)/, with: "&amp;"), depth = 0
        let isBalanced = text.allSatisfy {
            depth += $0 == "(" ? 1 : $0 == ")" ? -1 : 0
            return depth >= 0
        }
        if !isBalanced || depth > 0 { text = text.replacing("(", with: "\\(").replacing(")", with: "\\)") }
        append("](\(text)\(address.title.map { " \($0)" } ?? ""))".unicodeScalars, as: .other)
        openMarks.removeLast()
    }

    mutating func append(_ text: ArraySlice<Unicode.Scalar>, isHTML: Bool) { append(text, as: isHTML ? .verbatim : .text) }

    mutating func append(wordsOfPicture words: ArraySlice<Unicode.Scalar>) {
        append(words, as: words.elementsEqual(["\u{fffc}"]) ? .picture : .text)
    }

    mutating func append(code: ArraySlice<Unicode.Scalar>) {
        // As many backticks go around code as are nowhere next to each other in it.
        let inside = Set(code.split { $0 != "`" }.map(\.count))
        let mark = Array(repeating: "`" as Unicode.Scalar, count: (1...).first { !inside.contains($0) } ?? 1)
        // Whoever reads code with a space at both ends takes one away on each side.
        let needsSpaces = code.first == "`" || code.last == "`" || code.first == " " && code.last == " "
        let space: [Unicode.Scalar] = needsSpaces ? [" "] : []
        append(mark + space, as: .other)
        append(code, as: .verbatim)
        append(space + mark, as: .other)
    }

    private mutating func append(_ scalars: some Sequence<Unicode.Scalar>, as role: Sign.Role) {
        let around = openMarks.reduce(into: Marks()) { $0.formUnion(Marks($1)) }
        for scalar in scalars { signs.append(Sign(scalar: scalar, role: role, around: around)) }
    }

    // MARK: - What goes out

    /// The Markdown, and where each character of the rich text is in it. Both count in UTF-16.
    mutating func written() -> (text: String, places: [Range<Int>]) {
        let (stars, backticks) = rows()
        protectTildes(next: stars)
        makeMarksCount(stars)
        for mark in ["~", "*", "_"] as [Unicode.Scalar] { protectPairs(stars.filter { signs[$0.lowerBound].scalar == mark }) }
        protect(backticks: backticks)
        protectOthers()
        protectDefinition()

        var text = String.UnicodeScalarView(), places: [Range<Int>] = [], position = 0
        text.reserveCapacity(signs.count)
        places.reserveCapacity(signs.count)
        for sign in signs {
            guard sign.role != .picture else { places.append(position..<position); continue }
            let start = position, isPair = UTF16.width(sign.scalar) == 2
            if sign.isNumber {
                let number = "&#\(sign.scalar.value);".unicodeScalars
                text += number
                position += number.count
            } else {
                if sign.isEscaped { text.append("\\") }
                text.append(sign.scalar)
                position += (sign.isEscaped ? 1 : 0) + (isPair ? 2 : 1)
            }
            guard !sign.isMark else { continue }
            if isPair {
                places += sign.isNumber ? [start..<position, start..<position] : [start..<start + 1, start + 1..<position]
            } else {
                places.append(start..<position)
            }
        }
        return (String(text), places)
    }

    private func rows() -> (stars: [Row], backticks: [Row]) {
        var stars: [Row] = [], backticks: [Row] = [], index = 0
        while index < signs.count {
            let (scalar, role) = (signs[index].scalar, signs[index].role), start = index
            index += 1
            guard role != .verbatim, scalar == "*" || scalar == "_" || scalar == "~" || scalar == "`" else { continue }
            while index < signs.count, signs[index].scalar == scalar, signs[index].role == role { index += 1 }
            if scalar == "`" { backticks.append(start..<index) } else { stars.append(start..<index) }
        }
        return (stars, backticks)
    }

    /// The sign in front of a mark, as somebody reads it. Stars and underscores look through the tildes next to them.
    private func sign(before index: Int, for mark: Unicode.Scalar) -> (scalar: Unicode.Scalar, index: Int)? {
        var index = index - 1
        while index >= 0 {
            let sign = signs[index]
            if sign.isNumber { return (";", index) }
            if sign.scalar != "~" || mark == "~" { return (sign.scalar, index) }
            if sign.isEscaped { return ("\\", index) }
            index -= 1
        }
        return nil
    }

    /// The sign behind a mark.
    private func sign(at index: Int, for mark: Unicode.Scalar) -> (scalar: Unicode.Scalar, index: Int)? {
        var index = index
        while index < signs.count {
            let sign = signs[index]
            if sign.isNumber { return ("&", index) }
            if sign.isEscaped { return ("\\", index) }
            if sign.scalar != "~" || mark == "~" { return (sign.scalar, index) }
            index += 1
        }
        return nil
    }

    private mutating func escape(_ row: Row) { for index in row { signs[index].isEscaped = true } }

    /// Whether one of the two signs next to a row is like this.
    private func isNext(to row: Row, _ condition: (Sign) -> Bool) -> Bool {
        row.lowerBound > 0 && condition(signs[row.lowerBound - 1]) || row.upperBound < signs.count && condition(signs[row.upperBound])
    }

    /// A star next to a tilde would see what is behind it, such as a space. And Foundation does not say where a link is that ends with one.
    private mutating func protectTildes(next rows: [Row]) {
        for row in rows where signs[row.lowerBound].scalar == "~" && signs[row.lowerBound].role == .text {
            if isNext(to: row, { $0.role == .opening || $0.role == .closing || $0.role == .other && $0.scalar == "]" }) { escape(row) }
        }
    }

    /// `**` does not count between a letter and a sign such as `(`, and `_` not between letters. It does if the letter is a number.
    private mutating func makeMarksCount(_ rows: [Row]) {
        func isBlocked(_ row: Row, inside: Unicode.Scalar?) -> Bool { signs[row.lowerBound].scalar == "_" || inside?.isLetter == false }
        for row in rows.reversed() where signs[row.lowerBound].role == .opening {
            let mark = signs[row.lowerBound].scalar
            guard let outside = sign(before: row.lowerBound, for: mark), outside.scalar.isLetter else { continue }
            if isBlocked(row, inside: sign(at: row.upperBound, for: mark)?.scalar) { signs[outside.index].isNumber = true }
        }
        for row in rows where signs[row.lowerBound].role == .closing {
            let mark = signs[row.lowerBound].scalar
            guard let outside = sign(at: row.upperBound, for: mark), outside.scalar.isLetter else { continue }
            if isBlocked(row, inside: sign(before: row.lowerBound, for: mark)?.scalar) { signs[outside.index].isNumber = true }
        }
    }

    /// Escapes the stars, underscores or tildes that would find a partner. All rows are of the same sign.
    private mutating func protectPairs(_ rows: [Row]) {
        guard let first = rows.first else { return }
        let mark = signs[first.lowerBound].scalar
        // Of tildes, only the same number of them fits, and at most two. What counts for them is their number.
        var firstOpener: [Int: Int] = [:], lastCloser: [Int: Int] = [:], typed: [(row: Row, canOpen: Bool, canClose: Bool)] = []
        for row in rows {
            let sign = signs[row.lowerBound], number = mark == "~" ? row.count : 0
            let (canOpen, canClose) = abilities(of: row, mark)
            if sign.role == .opening, canClose { lastCloser[number] = row.lowerBound }
            guard sign.role == .text, !sign.isEscaped else { continue }
            if isNext(to: row, { $0.isMark && $0.scalar == mark }) || sign.around.contains(Marks(mark)) && (canOpen || canClose) {
                escape(row)
            } else if !sign.around.contains(Marks(mark)), mark != "~" || row.count < 3 {
                typed.append((row, canOpen, canClose))
                if canOpen, firstOpener[number] == nil { firstOpener[number] = row.lowerBound }
                if canClose { lastCloser[number] = row.lowerBound }
            }
        }
        for (row, canOpen, canClose) in typed {
            let number = mark == "~" ? row.count : 0
            if canOpen && lastCloser[number, default: -1] > row.lowerBound || canClose && firstOpener[number, default: .max] < row.lowerBound {
                escape(row)
            }
        }
    }

    /// Whether these signs can be the start of an emphasis, and its end.
    private func abilities(of row: Row, _ mark: Unicode.Scalar) -> (canOpen: Bool, canClose: Bool) {
        let (before, after) = (sign(before: row.lowerBound, for: mark)?.scalar, sign(at: row.upperBound, for: mark)?.scalar)
        // The start and the end of a text count as spaces.
        let (isAfterSpace, isBeforeSpace) = (before?.isMarkdownSpace ?? true, after?.isMarkdownSpace ?? true)
        let (isAfterLetter, isBeforeLetter) = (before?.isLetter == true, after?.isLetter == true)
        let isLeft = !isBeforeSpace && (isBeforeLetter || !isAfterLetter), isRight = !isAfterSpace && (isAfterLetter || !isBeforeLetter)
        guard mark == "_" else { return (isLeft, isRight) }
        return (isLeft && (!isRight || !isAfterSpace && !isAfterLetter), isRight && (!isLeft || !isBeforeSpace && !isBeforeLetter))
    }

    /// Escapes all backticks if one of them would find a partner, which has the same number of them, or if there is code. A
    /// backslash does not keep a backtick from being the end of code.
    private mutating func protect(backticks rows: [Row]) {
        let typed = rows.filter { signs[$0.lowerBound].role == .text }
        if typed.count < rows.count || Set(typed.map(\.count)).count < typed.count { for row in typed { escape(row) } }
    }

    private mutating func protectOthers() {
        let lastAngle = signs.lastIndex { $0.scalar == ">" } ?? 0
        var hasBracket = false, addresses: [Int] = []
        for index in signs.indices where signs[index].role == .text && signs[index].scalar.isASCIISign && !signs[index].isEscaped {
            let next = index + 1 < signs.count ? signs[index + 1] : nil, previous = index > 0 ? signs[index - 1] : nil
            let isEscaped: Bool
            switch signs[index].scalar {
            case "\\": isEscaped = next.map { $0.isNumber || $0.scalar.isASCIISign || $0.scalar == "\n" || $0.scalar == "\r" } ?? false
            case "[":
                isEscaped = signs[index].around.contains(.link)
                hasBracket = true
            case "]": isEscaped = signs[index].around.contains(.link) || hasBracket && (next?.scalar == "(" || next?.isMark == true && next?.scalar == "[")
            // `![a](b)` is a picture, `^[a](b)` a text with attributes, which only Foundation knows, and `[^a]` a footnote.
            case "!": isEscaped = next?.scalar == "[" && next?.isMark == true
            case "^": isEscaped = next?.scalar == "[" || previous?.scalar == "[" && previous?.isMark == true
            case "<": isEscaped = index < lastAngle && next.map { $0.scalar.isASCIILetter && !$0.isNumber || "/!?".unicodeScalars.contains($0.scalar) } ?? false
            case "&": isEscaped = isEntity(at: index)
            case ":", ".":
                isEscaped = false
                if !signs[index].around.contains(.link), isAddress(at: index) { addresses.append(index) }
            default: isEscaped = false
            }
            signs[index].isEscaped = isEscaped
        }
        // Foundation makes a link of an address on the web. Marks and backslashes would become a part of it.
        for index in addresses {
            let end = signs[index...].firstIndex { $0.scalar == "<" || $0.scalar.value == 32 || 9...13 ~= $0.scalar.value } ?? signs.count
            if signs[index...min(end, signs.count - 1)].contains(where: { $0.isMark || $0.isEscaped || $0.isNumber }) { signs[index].isEscaped = true }
        }
    }

    /// `[a]: b` at the start of a text is the address for a link somewhere else. Whoever reads the text does not see it.
    private mutating func protectDefinition() {
        guard signs.first?.scalar == "[", signs.first?.role == .text else { return }
        let end = signs.firstIndex { $0.scalar == "]" && !$0.isEscaped } ?? signs.endIndex
        if end + 1 < signs.count, signs[end + 1].scalar == ":" { signs[0].isEscaped = true }
    }

    /// Whether something like `&amp;` or `&#38;` starts here.
    private func isEntity(at index: Int) -> Bool {
        let name = signs[(index + 1)...].prefix(33).prefix { $0.role == .text && !$0.isNumber && $0.scalar != ";" }.map(\.scalar)
        let end = index + 1 + name.count
        guard let first = name.first, end < signs.count, signs[end].scalar == ";", signs[end].role == .text else { return false }
        return first == "#" ? name.count > 1 && name.dropFirst().allSatisfy(\.isASCIILetterOrDigit)
            : first.isASCIILetter && name.allSatisfy(\.isASCIILetterOrDigit)
    }

    /// Whether this is the `:` of `https://` or the first `.` of `www.`.
    private func isAddress(at index: Int) -> Bool {
        let word = signs[..<index].suffix(6).reversed().prefix { $0.role == .text && !$0.isNumber && $0.scalar.isASCIILetter }
        let name = String(String.UnicodeScalarView(word.reversed().map(\.scalar))).lowercased()
        if signs[index].scalar == "." { return name == "www" }
        return ["http", "https", "ftp"].contains(name) && signs[index...].dropFirst().prefix(2).allSatisfy { $0.scalar == "/" }
    }
}

extension Unicode.Scalar {
    /// A space within a line.
    var isSpace: Bool { value == 32 || value == 9 || !isASCII && properties.generalCategory == .spaceSeparator }
    var isLineBreak: Bool { 10...13 ~= value || value == 0x85 || value == 0x2028 || value == 0x2029 }

    /// What Markdown takes for a space.
    fileprivate var isMarkdownSpace: Bool { isSpace || 10...13 ~= value }
    fileprivate var isASCIILetter: Bool { "a"..."z" ~= self || "A"..."Z" ~= self }
    fileprivate var isASCIILetterOrDigit: Bool { isASCIILetter || "0"..."9" ~= self }
    fileprivate var isASCIISign: Bool { 33...126 ~= value && !isASCIILetterOrDigit }

    /// Whether it is no space and no sign. Of the signs outside of ASCII, only punctuation counts, and no symbols such as `€`.
    fileprivate var isLetter: Bool {
        if isASCII { return !isASCIISign && !isMarkdownSpace }
        return switch properties.generalCategory {
        case .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation, .initialPunctuation, .finalPunctuation, .otherPunctuation: false
        default: !isMarkdownSpace
        }
    }
}
