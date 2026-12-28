extension String {
    /// The text without the user names and passwords of the addresses in it (client-spec 5.3): `draggable("https://…@bank.example/")`.
    ///
    /// ``FyreDiagnostics`` does that with every message of the client. A password can have any character, also a quotation mark or a space. So this takes
    /// out everything up to the last `@` in front of the next `/`, `\`, `?` or `#`, and in a text with several addresses that can be more than a password.
    ///
    /// It goes through the text once, because a page can send one of any length.
    var withoutCredentials: String { utf8.contains(UInt8(ascii: "@")) ? removingCredentials(isCut: false) : self }

    /// If the text is only the beginning of another one, it can end in the middle of a password, where nobody sees any more that it is one. So then the name
    /// of a server at the end goes, too.
    fileprivate func removingCredentials(isCut: Bool) -> String {
        var result: [UInt8] = []
        result.reserveCapacity(utf8.count)
        // Where in `result` a user name can begin.
        var start: Int?
        var slashes = 0, isAfterScheme = false
        for byte in utf8 {
            switch byte {
            case UInt8(ascii: "/"), UInt8(ascii: "\\"):
                result.append(byte)
                slashes += 1
                // Browsers also take `https:/me@bank.example` for an address, and `https:me@bank.example`.
                start = slashes > 1 || isAfterScheme ? result.count : nil
            case UInt8(ascii: "?"), UInt8(ascii: "#"):
                result.append(byte)
                (start, slashes, isAfterScheme) = (nil, 0, false)
            case UInt8(ascii: "\t"), UInt8(ascii: "\n"), UInt8(ascii: "\r"):
                // They read it as if these were not there.
                result.append(byte)
            default:
                if byte == UInt8(ascii: "@"), let start {
                    result.removeSubrange(start...)
                    result += "…".utf8
                }
                result.append(byte)
                slashes = 0
                isAfterScheme = byte == UInt8(ascii: ":") && ["http:", "https:"].contains { result.ends(with: $0) }
                if isAfterScheme, start == nil { start = result.count }
            }
        }
        if isCut, let start {
            result.removeSubrange(start...)
            result += "…".utf8
        }
        return String(decoding: result, as: UTF8.self)
    }
}

extension StringProtocol {
    /// The beginning of a text of the page, for a message, without the user names and passwords of the addresses in it.
    func excerpt(_ length: Int) -> String {
        let beginning = prefix(length)
        return String(beginning).removingCredentials(isCut: beginning.endIndex < endIndex)
    }
}

extension [UInt8] {
    /// `text` is in lower case.
    fileprivate func ends(with text: String) -> Bool { suffix(text.utf8.count).elementsEqual(text.utf8) { $0 | 0x20 == $1 | 0x20 } }
}
