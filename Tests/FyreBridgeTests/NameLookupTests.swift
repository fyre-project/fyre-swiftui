import Foundation
import Synchronization
import Testing
import FyreBridge

/// From which servers a page may load, by where their names lead.
@Suite("Names of servers")
struct NameLookupTests {
    @Test("A page may not load from a server whose name leads into the network of the user", arguments: [
        ["192.168.1.1"], ["203.0.113.7", "10.0.0.1"], ["127.0.0.1"], ["::1"], ["fd00::1"], ["fe80::1%en0"], ["::ffff:192.168.1.1"],
    ])
    func network(addresses: [String]) async {
        let names = FyreNameLookup { $0 == "router.example" ? addresses : ["203.0.113.8"] }
        #expect(await !names.mayLoad(from: "router.example", on: ["app.example"]))
        #expect(await !names.mayLoad(from: "router.example", on: []))
    }

    /// A proxy can know a name that the system does not.
    @Test("A page may load from a server on the Internet, and from its own one", arguments: [["203.0.113.7", "2001:db8::7"], []])
    func internet(addresses: [String]) async {
        let names = FyreNameLookup { $0 == "cdn.example" ? addresses : ["10.0.0.1"] }
        #expect(await names.mayLoad(from: "cdn.example", on: ["app.example"]))
        #expect(await names.mayLoad(from: "app.example", on: ["app.example"]))
    }

    /// A company often has its pages on one server and its images on another, both in its own network.
    @Test("A page from the network of the user may load from there, too", arguments: [
        (["10.0.0.5"], ["10.0.0.9"], true), (["fd00::5"], ["192.168.1.9"], true), (["127.0.0.1"], ["10.0.0.9"], true),
        (["127.0.0.1"], ["::1"], true), (["10.0.0.5"], ["127.0.0.1"], false), (["10.0.0.5", "203.0.113.7"], ["10.0.0.9"], false),
        ([], ["10.0.0.9"], false),
    ] as [([String], [String], Bool)])
    func company(page: [String], server: [String], isAllowed: Bool) async {
        let names = FyreNameLookup { $0 == "app.example" ? page : server }
        #expect(await names.mayLoad(from: "images.example", on: ["app.example"]) == isAllowed)
    }

    @Test("All images from one server share a question about its name")
    @MainActor
    func oneQuestion() async {
        let questions = Mutex(0)
        let (answer, answering) = AsyncStream<Never>.makeStream()
        let names = FyreNameLookup { _ in
            questions.withLock { $0 += 1 }
            for await _ in answer {}
            return ["203.0.113.7"]
        }
        var waiting = 0
        let images = (1...100).map { _ in
            Task {
                waiting += 1
                return await names.addresses(of: "cdn.example")
            }
        }
        while waiting < 100 { await Task.yield() }
        answering.finish()
        for image in images { #expect(await image.value == ["203.0.113.7"]) }
        #expect(questions.withLock(\.self) == 1)
    }

    @Test("The system says where a name leads")
    func system() async {
        #expect(await FyreNameLookup.system.addresses(of: "localhost").contains("127.0.0.1"))
        #expect(await FyreNameLookup.system.addresses(of: "192.168.1.1") == ["192.168.1.1"])
    }
}
