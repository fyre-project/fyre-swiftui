import Foundation

/// An address, as an engine reads it with ``FyreEngineHost/address(_:relativeTo:)``.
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

    public init(url: URL, scheme: String, host: String, port: Int? = nil, hasCredentials: Bool = false) {
        self.url = url
        self.scheme = scheme
        self.host = host
        self.port = port
        self.hasCredentials = hasCredentials
    }

    /// The scheme, the host and the port, such as `https://app.example:8443`, or `nil` without a host.
    public var origin: String? {
        host.isEmpty ? nil : "\(scheme)://\(host)" + (port.map { ":\($0)" } ?? "")
    }
}
