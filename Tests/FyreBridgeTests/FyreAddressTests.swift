import Foundation
import Testing
import FyreCraneMock

/// What an address of the engine says. `FyreTCKTests` checks many more.
@Suite("Addresses")
struct FyreAddressTests {
    private let page = URL(string: "https://app.example/shop/orders")!

    @Test("An address says where it leads")
    func parts() throws {
        let address = try #require(LocalVMLMockHost.address("//Ada@[2001:DB8::0:1]:8443/a b", relativeTo: page))
        #expect(address.url.absoluteString == "https://Ada@[2001:db8::1]:8443/a%20b")
        #expect(address.scheme == "https")
        #expect(address.host == "[2001:db8::1]")
        #expect(address.port == 8443)
        #expect(address.hasCredentials)
        #expect(address.origin == "https://[2001:db8::1]:8443")
    }

    @Test("The usual port of a scheme belongs to no origin")
    func usualPort() throws {
        let address = try #require(LocalVMLMockHost.address("HTTPS://App.example:443", relativeTo: nil))
        #expect(address.url.absoluteString == "https://app.example/")
        #expect(address.port == nil)
        #expect(!address.hasCredentials)
        #expect(address.origin == "https://app.example")
    }

    @Test("An address without a server has no origin")
    func noOrigin() throws {
        let address = try #require(LocalVMLMockHost.address("mailto:help@app.example", relativeTo: nil))
        #expect(address.host.isEmpty)
        #expect(address.origin == nil)
    }

    @Test("A percent sign that starts no code leaves the others alone")
    func percentSign() throws {
        let address = try #require(LocalVMLMockHost.address("/100%/a%20b?c=%zz", relativeTo: page))
        #expect(address.url.absoluteString == "https://app.example/100%25/a%20b?c=%25zz")
    }

    @Test("An address that is not valid, or not complete without a page, is none", arguments: ["https://", "https://a:b/", "/orders"])
    func invalid(address: String) {
        #expect(LocalVMLMockHost.address(address, relativeTo: nil) == nil)
    }
}
