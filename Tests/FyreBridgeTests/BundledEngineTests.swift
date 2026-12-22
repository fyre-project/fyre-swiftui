import Foundation
import Testing
import FyreBridge

@Suite("Bundled engine")
struct BundledEngineTests {
    @Test("Vendor/CraneMock.lock names the version of the engine that this package links")
    func lockFileNamesTheEngine() throws {
        let repository = URL(filePath: #filePath)
            .deletingLastPathComponent() // FyreBridgeTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent()
        let lock = try String(contentsOf: repository.appending(path: "Vendor/CraneMock.lock"), encoding: .utf8)
        #expect(lock.contains("\nversion v\(FyreWireCodec.craneMockVersion)\n"))
    }
}
