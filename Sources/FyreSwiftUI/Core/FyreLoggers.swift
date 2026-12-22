import Foundation
import os

/// Centralized Apple unified logging (`os.Logger`) hub for `FyreSwiftUI`.
///
/// All runtime logs share subsystem `dev.fyre.crane` so developers can inspect
/// console messages, network/media loads, modifier issues, DOM mutations, navigation,
/// and DevTools endpoints from Console.app or `log stream --predicate 'subsystem == "dev.fyre.crane"'`.
///
/// Anything that comes from a page, a script, a server or a user shows as `<private>` there. Only Xcode
/// shows it, for an app that it runs. Of an address, the log shows the scheme and host.
public enum FyreLoggers {
    public static let subsystem = "dev.fyre.crane"

    public static let console = Logger(subsystem: subsystem, category: "console")
    public static let network = Logger(subsystem: subsystem, category: "network")
    public static let modifiers = Logger(subsystem: subsystem, category: "modifiers")
    public static let dom = Logger(subsystem: subsystem, category: "dom")
    public static let navigation = Logger(subsystem: subsystem, category: "navigation")
    public static let engine = Logger(subsystem: subsystem, category: "engine")
    public static let devtools = Logger(subsystem: subsystem, category: "devtools")
    public static let media = Logger(subsystem: subsystem, category: "media")
}

extension URL {
    /// The part of an address that a log may show, such as `https://app.example`. The rest can hold a login token.
    var schemeAndHost: String {
        let scheme = scheme.map { "\($0):" } ?? ""
        let host = host().map { "//\($0)" } ?? ""
        return scheme + host
    }
}
