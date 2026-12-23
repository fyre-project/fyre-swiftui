import Foundation
import Network

/// The addresses that a page gives, in an attribute, a style or a script.
///
/// Each is read as a browser does, and what counts is where it leads and not how it is written (client-spec 5.3).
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

        /// Tells the author of a page which addresses are allowed.
        var rule: String {
            switch self {
            case .navigation: "The address of a page starts with https, and has no user name."
            case .link: "A link leads to an https, http, mailto or tel address, without a user name."
            case .share: "Only an https or http address can be shared, without a user name."
            case .image: "An image has an https address outside of the user's network, or is written as data:image/png;base64,…"
            case .embeddedImage: "An offline, loading or error screen loads nothing from the network. Its images are symbols, images of the app, or written as data:image/png;base64,…"
            case .font: "A font has an https address outside of the user's network, or is written as data:font/ttf;base64,…"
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
        guard let url = resolvedURL(address, relativeTo: page) else { return nil }
        let isAllowed = switch (context, url.scheme) {
        case (.image, "data"), (.embeddedImage, "data"): imageTypes.contains(url.dataType)
        case (.embeddedImage, _): false
        case (.image, "https"), (.font, "https"): isAllowedHost(of: url, on: page)
        case (.image, "http"), (.font, "http"): isAllowedHost(of: url, on: page) && isOnThisComputer(page)
        case (_, "https"), (_, "http"): true
        case (.link, "mailto"), (.link, "tel"): true
        case (.font, "data"): fontTypes.contains(url.dataType)
        default: false
        }
        return isAllowed ? url : nil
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
        guard let url = resolvedURL(address, relativeTo: nil), let scheme = url.scheme, let site = url.site else { return nil }
        let isSafe = scheme == "https" || ["localhost", "127.0.0.1", "::1"].contains(url.host())
        return isSafe ? "\(scheme)://\(site)" : nil
    }

    // MARK: - Reading an Address

    private nonisolated static let blanks = CharacterSet(charactersIn: "\0"..." ")
    private nonisolated static let kept = CharacterSet.urlQueryAllowed.union(CharacterSet(charactersIn: "%"))
    private nonisolated static let keptBeforeSplitting = kept.union(CharacterSet(charactersIn: "#[]\\"))

    /// Resolves an address with the URL algorithm of browsers (https://url.spec.whatwg.org/). Returns `nil` if a
    /// browser refuses it, and also if a website has a user name, which can hide where the address leads.
    private nonisolated static func resolvedURL(_ address: String, relativeTo page: URL?) -> URL? {
        var text = address.trimmingCharacters(in: blanks)
        if text.utf8.contains(where: { $0 < 0x20 }) {
            text.unicodeScalars.removeAll { "\t\n\r".unicodeScalars.contains($0) }
        }
        if text.utf8.count >= 5, text.prefix(5).lowercased() == "data:" {
            return URL(string: "data:" + text.dropFirst(5))
        }
        text = escaped(text, keeping: keptBeforeSplitting)
        guard !text.isEmpty else { return nil }

        var rest = Substring(text)
        var scheme: String?
        if let match = text.prefixMatch(of: /([A-Za-z][A-Za-z0-9+.\-]*):/) {
            let name = match.1.lowercased()
            rest = rest[match.range.upperBound...]
            guard name == "https" || name == "http" else {
                return URL(string: name + ":" + escaped(rest, keeping: kept), encodingInvalidCharacters: false)
            }
            scheme = name
        }

        let fragment = rest.firstIndex(of: "#").map { rest[$0...] } ?? ""
        rest = rest.dropLast(fragment.count)
        var query = String(rest.firstIndex(of: "?").map { rest[$0...] } ?? "")
        var path = String(rest.dropLast(query.count).replacing("\\", with: "/"))

        let base = page.flatMap { resolvedURL($0.absoluteString, relativeTo: nil) }.flatMap { $0.site == nil ? nil : $0 }
        guard let scheme = scheme ?? base?.scheme else { return nil }
        var site = base?.site
        if let base, scheme == base.scheme, !path.hasPrefix("//") {
            let basePath = base.path(percentEncoded: true)
            if path.isEmpty {
                path = basePath
                if query.isEmpty { query = base.query(percentEncoded: true).map { "?" + $0 } ?? "" }
            } else if !path.hasPrefix("/") {
                path = basePath.prefix(through: basePath.lastIndex(of: "/") ?? basePath.startIndex) + path
            }
        } else {
            path = String(path.drop { $0 == "/" })
            let host = path.prefix { $0 != "/" }
            site = normalizedSite(host, scheme: scheme)
            path = String(path.dropFirst(host.count))
        }
        guard let site else { return nil }

        return URL(
            string: "\(scheme)://\(site)"
                + escaped(withoutDotSegments(path), keeping: kept)
                + escaped(query, keeping: kept)
                + (fragment.isEmpty ? "" : "#" + escaped(fragment.dropFirst(), keeping: kept)),
            encodingInvalidCharacters: false
        )
    }

    /// Escapes what `URL` does not take. What is escaped already stays as it is.
    private nonisolated static func escaped(_ text: some StringProtocol, keeping kept: CharacterSet) -> String {
        let escaped = text.addingPercentEncoding(withAllowedCharacters: kept) ?? ""
        return escaped.contains("%") ? escaped.replacing(/%(?![0-9A-Fa-f]{2})/, with: "%25") : escaped
    }

    private nonisolated static func withoutDotSegments(_ path: String) -> String {
        var result: [Substring] = []
        var isFolder = false
        for segment in path.split(separator: "/", omittingEmptySubsequences: false).dropFirst() {
            let dots = segment.utf8.count > 6 ? nil : segment.lowercased().replacing("%2e", with: ".")
            isFolder = dots == "." || dots == ".."
            if dots == ".." {
                _ = result.popLast()
            } else if !isFolder {
                result.append(segment)
            }
        }
        return "/" + result.joined(separator: "/") + (isFolder && !result.isEmpty ? "/" : "")
    }

    /// The host and the port of a website, as a browser writes them.
    private nonisolated static func normalizedSite(_ text: Substring, scheme: String) -> String? {
        guard let match = text.wholeMatch(of: /(\[[0-9A-Fa-f:.]+\]|[^\[\]:@]+)(?::([0-9]*))?/),
              let host = normalizedHost(match.1)
        else {
            return nil
        }
        guard let digits = match.2, !digits.isEmpty else { return host }
        guard let port = UInt16(digits) else { return nil }
        return port == (scheme == "https" ? 443 : 80) ? host : "\(host):\(port)"
    }

    private nonisolated static func normalizedHost(_ text: Substring) -> String? {
        if text.hasPrefix("[") {
            return IPv6Address(String(text.dropFirst().dropLast())).map { "[\($0)]" }
        }
        // Foundation knows how to write a name with other letters than those of ASCII.
        var components = URLComponents()
        components.host = text.removingPercentEncoding
        guard let host = components.encodedHost?.lowercased(), host.wholeMatch(of: /[a-z0-9._\-]+/) != nil else {
            return nil
        }
        // A name that ends with a number is an IPv4 address.
        let name = host.hasSuffix(".") ? String(host.dropLast()) : host
        return name.firstMatch(of: /(^|\.)([0-9]+|0x[0-9a-f]*)$/) == nil ? host : normalizedIPv4(name)
    }

    /// `2130706433`, `0x7f.1` and `0177.0.0.1` are all 127.0.0.1.
    private nonisolated static func normalizedIPv4(_ text: String) -> String? {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        var address: UInt32 = 0
        for (index, part) in parts.enumerated() {
            let number = part.hasPrefix("0x")
                ? UInt32("0" + part.dropFirst(2), radix: 16)
                : UInt32(part, radix: part.hasPrefix("0") ? 8 : 10)
            // The last number fills all bytes that are left.
            let bits = index == parts.count - 1 ? 32 - 8 * index : 8
            guard index < 4, let number, number >> bits == 0 else { return nil }
            address = address << bits | number
        }
        return [24, 16, 8, 0].map { String(address >> $0 & 0xFF) }.joined(separator: ".")
    }

    // MARK: - The Network of the User

    /// A page loads nothing from the network of the user, unless it comes from the same host itself.
    private nonisolated static func isAllowedHost(of url: URL, on page: URL?) -> Bool {
        guard let target = url.host() else { return false }
        return Place(target) == .internet || target == host(of: page)
    }

    /// Like the check of the address, but also asks where the name of the host leads. A page whose own server is in the
    /// network of the user loads from there, too: a company can have its pages on one server and its images on another.
    nonisolated static func canLoad(from url: URL, on page: URL?, names: FyreNameLookup) async -> Bool {
        guard let target = url.host() else { return false }
        let own = host(of: page)
        if target == own { return true }
        guard let place = await names.addresses(of: target).map(Place.init).max(), place > .internet else { return true }
        guard let own, let ownPlace = await names.addresses(of: own).map(Place.init).min() else { return false }
        return place <= ownPlace
    }

    private nonisolated static func host(of page: URL?) -> String? {
        page.flatMap { resolvedURL($0.absoluteString, relativeTo: nil) }?.host()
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
    /// The host and the port of a website whose address is in its normal form.
    var site: String? {
        guard isWebsite else { return nil }
        let parts = absoluteString.split(separator: "/", maxSplits: 3, omittingEmptySubsequences: false)
        return parts.count > 2 ? String(parts[2]) : nil
    }

    /// The type of what a `data:` address holds, such as `image/png`.
    var dataType: String {
        absoluteString.prefix { $0 != "," && $0 != ";" }.dropFirst("data:".count).lowercased()
    }
}
