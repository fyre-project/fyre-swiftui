import Foundation
import Network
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
    /// For a redirect, `page` is the address that it comes from.
    public nonisolated static func sanitizedURL(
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
    public func safeURL(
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

    /// Where a `<Link>` leads.
    func linkURL(relativeTo page: URL?, session: FyreTabSession?) -> URL? {
        let name = attributeValue(for: "destination")?.contains { !$0.isWhitespace } == true ? "destination" : "href"
        guard attributeValue(for: name)?.contains(where: { !$0.isWhitespace }) == true else {
            FyreDiagnostics.emit(
                code: .attr001,
                message: "A <Link> without an address does nothing.",
                hint: "Say where it leads with 'destination'.",
                node: self,
                session: session,
                dedupeKey: "link-url:\(id)",
                deferSessionRecord: true
            )
            return nil
        }
        return safeURL(for: name, relativeTo: page, context: .link, session: session)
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

    // MARK: - The Network of the User

    /// A page loads nothing from the network of the user, unless it comes from the same host itself.
    private nonisolated static func isAllowedHost(of target: FyreAddress, on page: URL?) -> Bool {
        guard let host = host(of: target) else { return false }
        return Place(host) == .internet || host == Self.host(of: page)
    }

    /// Like the check of the address, but also asks where the name of the host leads. A page whose own server is in the
    /// network of the user loads from there, too: a company can have its pages on one server and its images on another.
    nonisolated static func canLoad(from url: URL, on page: URL?, names: FyreNameLookup) async -> Bool {
        guard let target = host(of: url) else { return false }
        let own = host(of: page)
        if target == own { return true }
        guard let place = await names.addresses(of: target).map(Place.init).max(), place > .internet else { return true }
        guard let own, let ownPlace = await names.addresses(of: own).map(Place.init).min() else { return false }
        return place <= ownPlace
    }

    private nonisolated static func host(of url: URL?) -> String? {
        url.flatMap { FyreAddress($0.absoluteString) }.flatMap(host)
    }

    /// The system wants an IPv6 address without its brackets.
    private nonisolated static func host(of address: FyreAddress) -> String? {
        address.host.isEmpty ? nil : address.host.trimmingCharacters(in: ["[", "]"])
    }

    /// Whether a page comes over http from this computer, as during development.
    private nonisolated static func isOnThisComputer(_ page: URL?) -> Bool {
        page.flatMap { site(of: $0.absoluteString) }?.hasPrefix("http:") == true
    }

    /// Where a host is, from far away to very near. A page may not load from a place that is nearer than its own.
    private nonisolated enum Place: Comparable {
        case internet
        /// The network of the user.
        case network
        /// The computer of the user.
        case computer

        init(_ host: String) {
            let name = host.hasSuffix(".") ? String(host.dropLast()) : host
            let ipv6 = IPv6Address(host)
            if name == "localhost" || name.hasSuffix(".localhost") {
                self = .computer
            } else if let address = IPv4Address(host) ?? ipv6?.asIPv4 {
                self = switch (address.rawValue[0], address.rawValue[1]) {
                case (0, _), (127, _): .computer
                case (10, _), (169, 254), (172, 16...31), (192, 168): .network
                default: .internet
                }
            } else if let ipv6, ipv6.isAny || ipv6.isLoopback {
                self = .computer
            } else if let ipv6, ipv6.isLinkLocal || ipv6.isUniqueLocal {
                self = .network
            } else {
                self = .internet
            }
        }
    }
}

extension URLRequest {
    /// The request that follows a redirect to this one, or `nil` if the page may not load from there.
    func checkedRedirect(
        on page: URL?, context: FyreNode.FyreURLContext, names: FyreNameLookup
    ) async -> URLRequest? {
        guard let address = url?.absoluteString,
              let target = FyreNode.sanitizedURL(from: address, relativeTo: page, context: context),
              target.isWebsite, await FyreNode.canLoad(from: target, on: page, names: names) else { return nil }
        var request = self
        request.url = target
        return request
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
