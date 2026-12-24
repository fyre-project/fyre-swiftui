/// The name of an event that a modifier sends, such as `rowShown`.
///
/// Anyone who can write a style can name an event. So the names that the client and the engine use themselves are refused.
/// Otherwise a style could press a button, or tell the page that the user has gone back.
public struct FyreEventName: Sendable, Equatable {
    public let rawValue: String

    /// Reads the name from an argument of `modifier`, written as `rowShown` or `"rowShown"`.
    public init(_ argument: ModifierArgument, modifier: String) throws {
        let name = argument.expression.identifierName ?? String(syntax: argument.expression)
        let reason: String
        if let name, !name.isEmpty, !name.hasPrefix("$") {
            guard Self.isReserved(name) else {
                rawValue = name
                return
            }
            reason = "'\(name.prefix(80))' is a name that the client and the engine use themselves, "
                + "so a style cannot send it. Use a name of your own, such as 'rowShown'."
        } else {
            reason = "expected the name of an event, such as 'rowShown'"
        }
        throw ModifierParseError.invalidArgumentValue(
            modifier: modifier,
            argument: argument.label ?? "event name",
            reason: reason
        )
    }

    /// The names in client-spec 4.2, "Events From Styles", in lowercase: first those of elements, then those of the page.
    private static let reservedNames: Set<String> = [
        "click", "dblclick", "auxclick", "contextmenu", "input", "beforeinput", "textinput", "change", "submit", "reset",
        "invalid", "formdata", "focus", "blur", "focusin", "focusout", "domactivate", "domfocusin", "domfocusout",
        "select", "selectionchange", "copy", "cut", "paste", "drop", "scroll", "scrollend", "wheel", "gotpointercapture",
        "lostpointercapture", "load", "error", "abort", "toggle", "close", "cancel", "dismiss", "refresh", "success",
        "failure",

        "domcontentloaded", "readystatechange", "pageshow", "pagehide", "pagereveal", "pageswap", "visibilitychange",
        "beforeunload", "unload", "popstate", "hashchange", "message", "messageerror", "storage", "online", "offline",
        "resize", "languagechange", "beforeprint", "afterprint", "unhandledrejection", "rejectionhandled",
    ]

    private static let reservedPrefixes = ["key", "mouse", "pointer", "touch", "drag", "composition"]

    static func isReserved(_ name: String) -> Bool {
        // Only the case of ASCII letters is ignored.
        let bytes = name.utf8.map { (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains($0) ? $0 + 32 : $0 }
        return reservedNames.contains(String(decoding: bytes, as: UTF8.self))
            || reservedPrefixes.contains { bytes.starts(with: $0.utf8) }
    }
}

extension FyreEventName: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
        try? self.init(ModifierArgument(expression: syntax), modifier: "FyreEventName")
    }
}
