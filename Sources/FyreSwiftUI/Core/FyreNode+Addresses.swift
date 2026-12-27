import Foundation
import FyreBridge

/// The addresses that a page gives, in an attribute, a style or a script.
///
/// ``FyreAddress`` reads each as a browser does, and what counts is where it leads and not how it is written
/// (client-spec 5.3).
extension FyreNode {
    /// What an address of a page is for.
    public enum FyreURLContext: String, Sendable, CaseIterable {
        case navigation
        case link
        case share
        case image
        /// An image that holds its own data, on a screen that loads nothing from the network.
        case embeddedImage
        case font
        case video

        /// Tells the author of a page which addresses are allowed.
        var rule: String {
            switch self {
            case .navigation: "The address of a page starts with https, and has no user name."
            case .link: "A link leads to an https, http, mailto or tel address, without a user name."
            case .share: "Only an https or http address can be shared, without a user name."
            case .image: "An image has an https address outside of the user's network, or is written as data:image/png;base64,…"
            case .embeddedImage: "An offline, loading or error screen loads nothing from the network. Its images are symbols, images of the app, or written as data:image/png;base64,…"
            case .font: "A font has an https address outside of the user's network, or is written as data:font/ttf;base64,…"
            case .video: "A video has an https address outside of the user's network."
            }
        }
    }

    private nonisolated static let imageTypes: Set<String> = [
        "image/png", "image/jpeg", "image/jpg", "image/gif", "image/webp", "image/avif", "image/heic", "image/heif",
    ]

    private nonisolated static let fontTypes: Set<String> = [
        "font/ttf",
        "font/otf",
        "font/woff2",
        "font/sfnt",
        "font/collection",
        "application/font-sfnt",
        "application/x-font-ttf",
        "application/x-font-truetype",
        "application/x-font-opentype",
        "application/vnd.ms-opentype",
    ]

    /// Resolves an address against the page that it is written in, and returns it if it is allowed for its purpose.
    ///
    /// For an image, a font and a video, that is only for the author of the page. The engine checks more, such as where the name of a server
    /// leads.
    nonisolated static func sanitizedURL(
        from address: String,
        relativeTo page: URL? = nil,
        context: FyreURLContext
    ) -> URL? {
        // A browser reads an empty address as the page itself.
        guard address.contains(where: { !$0.isWhitespace }),
              let target = FyreAddress(address, relativeTo: page), !target.hasCredentials else { return nil }
        let isAllowed = switch (context, target.scheme) {
        case (.image, "data"), (.embeddedImage, "data"): imageTypes.contains(target.url.dataType)
        case (.embeddedImage, _): false
        case (.image, "https"), (.font, "https"), (.video, "https"): isAllowedHost(of: target, on: page)
        case (.image, "http"), (.font, "http"), (.video, "http"): isAllowedHost(of: target, on: page) && isOnThisComputer(page)
        case (_, "https"), (_, "http"): true
        case (.link, "mailto"), (.link, "tel"): true
        case (.font, "data"): fontTypes.contains(target.url.dataType)
        default: false
        }
        return isAllowed ? target.url : nil
    }

    /// Reads an address attribute. Reports `FYRE-ATTR-001` if there is one that is not allowed.
    func safeURL(
        for name: String,
        relativeTo page: URL? = nil,
        context: FyreURLContext,
        session: FyreTabSession? = nil
    ) -> URL? {
        guard let address = attributeValue(for: name), !address.allSatisfy(\.isWhitespace) else { return nil }
        if let url = Self.sanitizedURL(from: address, relativeTo: page, context: context) { return url }
        FyreDiagnostics.emit(
            code: .attr001,
            message: "Refused the address \(name)=\"\(address)\".",
            hint: context.rule,
            node: self,
            session: session,
            dedupeKey: "attr-url:\(id):\(name):\(address)",
            deferSessionRecord: true
        )
        return nil
    }

    /// What SwiftUI gets as the address of a `<Link>`. Without one that is allowed, it leads nowhere. The engine follows the link after a
    /// tap, so it also says what is wrong with an address.
    func linkURL(relativeTo page: URL?) -> URL {
        let addresses = ["destination", "href"].compactMap { attributeValue(for: $0) }
        let address = addresses.first { $0.contains { !$0.isWhitespace } } ?? ""
        return Self.sanitizedURL(from: address, relativeTo: page, context: .link) ?? URL(string: "about:blank")!
    }

    /// The site of an address, such as `https://app.example`, or `nil` if no app can have pages there.
    ///
    /// Anyone in the network can change what comes over http, so this only counts for a server on this computer.
    nonisolated static func site(of address: String) -> String? {
        guard let target = FyreAddress(address), !target.hasCredentials else { return nil }
        let isSafe = switch target.scheme {
        case "https": true
        case "http": ["localhost", "127.0.0.1", "[::1]"].contains(target.host)
        default: false
        }
        return isSafe ? target.origin : nil
    }

    /// A page loads nothing from the network of the user, unless it comes from the same host itself.
    private nonisolated static func isAllowedHost(of target: FyreAddress, on page: URL?) -> Bool {
        guard !target.host.isEmpty else { return false }
        return FyreServerPlace(host: target.host) == .internet || target.host == page.flatMap { FyreAddress($0.absoluteString) }?.host
    }

    /// Whether a page comes over http from this computer, as during development.
    private nonisolated static func isOnThisComputer(_ page: URL?) -> Bool {
        page.flatMap { site(of: $0.absoluteString) }?.hasPrefix("http:") == true
    }
}

extension String {
    /// An address for the console, without a user name and a password (client-spec 5.3): `https://…@bank.example/`.
    var withoutCredentials: String {
        replacing(/^(\s*(?:[a-z][a-z0-9+.\-]*:)?[\/\\]{2,}|\s*https?:[\/\\]*)[^\/\\?#]*@/.ignoresCase()) { "\($0.1)…@" }
    }
}

extension URL {
    /// Whether a browser shows what is at the address.
    var isWebsite: Bool {
        let scheme = scheme?.lowercased()
        return scheme == "https" || scheme == "http"
    }
}

private extension URL {
    /// The type of what a `data:` address holds, such as `image/png`.
    var dataType: String {
        absoluteString.prefix { $0 != "," && $0 != ";" }.dropFirst("data:".count).lowercased()
    }
}
