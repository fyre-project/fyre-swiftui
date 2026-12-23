import CCraneMock
import Foundation

/// An address, read as a browser does it (https://url.spec.whatwg.org/). The engine reads it, on any thread.
public struct FyreAddress: Sendable, Equatable {
    /// The full address in its normal form, such as `https://app.example/logo.png`.
    public let url: URL
    /// In lower case.
    public let scheme: String
    /// As DNS knows it, such as `xn--mnchen-3ya.example`. An IPv6 address is in brackets. Empty if there is none, as in
    /// `mailto:`.
    public let host: String
    /// `nil` if it is the usual one of the scheme.
    public let port: Int?
    /// Whether there is a user name or a password, which can hide where the address leads.
    public let hasCredentials: Bool

    /// Returns `nil` if the address is not valid. One that is not complete needs the address of its page.
    public init?(_ address: String, relativeTo page: URL? = nil) {
        // This engine only knows the letters of Latin, Greek, Cyrillic, Chinese, Japanese and Korean in the name of a server.
        var wire = crane_owned_bytes_t()
        let status = withCraneBytes(address) { address in
            withCraneBytes(page?.absoluteString ?? "") { page in crane_resolve_url(address, page, &wire) }
        }
        defer { crane_bytes_free(wire) }
        guard status == CRANE_MOCK_OK else { return nil }
        var decoder = CraneWireDecoder(owned: wire)
        do {
            var address = try decoder.readString()
            // `URL` would write every `%` as `%25` if one of them stands alone.
            if address.utf8.contains(UInt8(ascii: "%")) {
                address = address.replacing(/%(?![0-9A-Fa-f]{2})/, with: "%25")
            }
            guard let url = URL(string: address) else { return nil }
            self.url = url
            scheme = try decoder.readString()
            host = try decoder.readString()
            port = try decoder.readOptI32().map(Int.init)
            hasCredentials = try decoder.readBool()
        } catch {
            return nil
        }
    }

    /// The scheme, the host and the port, such as `https://app.example:8443`, or `nil` without a host.
    public var origin: String? {
        host.isEmpty ? nil : "\(scheme)://\(host)" + (port.map { ":\($0)" } ?? "")
    }
}
