//
//  FyreTextLimit.swift
//  FyreSwiftUI
//

/// What a text control does not take from the user, as in a browser (client-spec 4.5). The page can still set any text.
@MainActor
struct FyreTextLimit {
    /// What stays of a text that the user has written, and where the cursor is then.
    struct Cut: Equatable {
        let text: String
        let cursor: Int
    }

    let isReadOnly: Bool
    /// In UTF-16 code units, as a script counts.
    private let maxLength: Int?
    /// Whether the text is Markdown. A part of it could mean something else.
    private let isMarkdown: Bool

    init(of node: FyreNode) {
        isReadOnly = node.presenceBool(for: "readonly")
        // A number or a date has no length.
        maxLength = TextField.hasFormat(node) ? nil : node.attributeValue(for: "maxlength").flatMap(Self.length)
        #if os(tvOS) || os(watchOS)
        isMarkdown = false
        #else
        isMarkdown = TextEditor.isRichEditor(node)
        #endif
    }

    /// Reads a length by the "rules for parsing non-negative integers" of the HTML standard. `10px` is 10. Without a number, or with
    /// one below 0 such as `-1`, there is no limit.
    private static func length(_ text: String) -> Int? {
        var rest = text.unicodeScalars.drop { " \t\n\r\u{C}".unicodeScalars.contains($0) }
        let isNegative = rest.first == "-"
        if isNegative || rest.first == "+" { rest.removeFirst() }
        let length = Int(String(rest.prefix { ("0"..."9").contains($0) }))
        return isNegative && length != 0 ? nil : length
    }

    var isNone: Bool { !isReadOnly && maxLength == nil }

    /// Cuts a text that the user has made out of `old`. As in a browser, only what is new gets shorter. Returns nil if all of
    /// it can stay.
    func cut(_ new: String, from old: String) -> Cut? {
        let start = zip(old, new).prefix { $0 == $1 }.count
        let head = new.prefix(start)
        if isReadOnly { return new == old ? nil : Cut(text: old, cursor: head.utf16.count) }
        guard let maxLength, new.utf16.count > maxLength else { return nil }
        if isMarkdown { return new.utf16.count > old.utf16.count ? Cut(text: old, cursor: 0) : nil }

        let sameAtEnd = zip(old.reversed(), new.reversed()).prefix { $0 == $1 }.count
        let tail = new.suffix(min(sameAtEnd, min(old.count, new.count) - start))
        var room = maxLength - head.utf16.count - tail.utf16.count
        let added = new.dropFirst(start).dropLast(tail.count).prefix {
            room -= $0.utf16.count
            return room >= 0
        }
        let text = String(head) + added + tail
        return text == new ? nil : Cut(text: text, cursor: head.utf16.count + added.utf16.count)
    }
}
