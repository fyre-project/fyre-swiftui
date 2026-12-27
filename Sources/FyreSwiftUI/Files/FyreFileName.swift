import Foundation
import UniformTypeIdentifiers

/// What the user calls a file that a server or a page has made, and whether the system may open it (client-spec 9.6).
struct FyreFileName: Sendable, Equatable {
    /// With its ending, as the user sees it and as it is on the disk.
    let text: String
    let type: UTType
    /// False for a program, a script, HTML and SVG. The user can only save them.
    let canOpen: Bool

    init(_ name: String, mimeType: String?, in appLocale: Locale) {
        self.init(name, type: mimeType.flatMap { UTType(mimeType: $0) }, in: appLocale)
    }

    /// `name` comes from a stranger, and can be empty.
    init(_ name: String, type: UTType?, in appLocale: Locale) {
        var text = Self.clean(name)
        if text.isEmpty { text = String(.ofClient("File"), in: appLocale) }
        // `application/octet-stream` and a type that the system does not know say nothing.
        let named = type.flatMap { $0 == .data || $0.isDynamic ? nil : $0 }
        let written = Self.type(ofEndingIn: text)
        let deceives = written.map { ending in ending.isProgram && named.map(ending.conforms) == false } ?? false
        if written == nil || deceives, let ending = named?.preferredFilenameExtension { text += ".\(ending)" }
        self.text = text
        self.type = Self.type(ofEndingIn: text) ?? named ?? .data
        canOpen = ![self.type, named].compactMap(\.self).contains { $0.isProgram || $0.isWebPage }
    }

    /// `nil` if there is none. The end of `Report 2.1` is none either.
    private static func type(ofEndingIn name: String) -> UTType? {
        let ending = (name as NSString).pathExtension
        return ending.allSatisfy(\.isNumber) ? nil : UTType(filenameExtension: ending)
    }

    // MARK: - What Could Deceive the User

    private static let maximumBytes = 200
    /// Anything longer is no ending that a system would know.
    private static let maximumEndingBytes = 32

    /// Leaves out folders, and dots and white space at both ends. Writes `_` for what a system forbids and what could deceive the user. The
    /// engine has done the same with the name from a server.
    static func clean(_ name: String) -> String {
        let signs = name.unicodeScalars
        let start = signs.lastIndex { $0 == "/" || $0 == "\\" }.map(signs.index(after:)) ?? signs.startIndex
        let allowed = String.UnicodeScalarView(signs[start...].map { isForbidden($0) ? "_" : $0 })
        guard let first = allowed.firstIndex(where: { !isEmpty($0) }), let last = allowed.lastIndex(where: { !isEmpty($0) }) else {
            return ""
        }
        return shortened(String(allowed[first...last]))
    }

    /// Signs that no file can have on some system, control characters, line breaks, and signs that nobody sees or that change the direction
    /// of the text.
    private static func isForbidden(_ sign: Unicode.Scalar) -> Bool {
        switch sign.value {
        case 0...0x1F, 0x7F...0x9F, 0xAD, 0x061C, 0x200B...0x200F, 0x2028...0x202E, 0x2060...0x206F: true
        case 0xFEFF, 0xFFF9...0xFFFB, 0xE0001...0xE007F: true
        default: ["\"", "*", ":", "<", ">", "?", "|"].contains(sign)
        }
    }

    private static func isEmpty(_ sign: Unicode.Scalar) -> Bool { sign == "." || sign.properties.isWhitespace }

    /// The ending says what the file is, so it stays.
    private static func shortened(_ name: String) -> String {
        guard name.utf8.count > maximumBytes else { return name }
        let dot = name.lastIndex(of: ".") ?? name.endIndex
        let ending = name[dot...].utf8.count <= maximumEndingBytes ? name[dot...] : ""
        var length = ending.utf8.count
        let start = name.dropLast(ending.count).unicodeScalars.prefix { sign in
            length += sign.utf8.count
            return length <= maximumBytes
        }
        return String(start) + ending
    }
}

private extension UTType {
    /// Whether the system runs a file of this type, or goes somewhere else with it.
    var isProgram: Bool {
        conforms(to: .executable) || conforms(to: .script) || conforms(to: .internetLocation)
            || ["com.apple.terminal.settings", "com.apple.installer-package-archive"].contains(identifier)
    }

    /// Whether the preview shows it as a website. It runs no script, but it loads the pictures and styles in it from any
    /// server, which then learns that somebody has opened the file. SVG is no other than HTML there.
    var isWebPage: Bool {
        conforms(to: .html) || conforms(to: .webArchive) || conforms(to: .svg)
            || ["public.xhtml", "org.ietf.mhtml"].contains(identifier)
    }
}
