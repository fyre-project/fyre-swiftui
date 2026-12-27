#if os(macOS)
import Foundation
import Testing
import FyreTestSupport

/// This package gives a page what SwiftUI has. What another framework has comes from a library in a repository of its own, so that no app links what it does
/// not use.
@Suite("Frameworks", .oneAtATime)
struct FrameworkTests {
    @Test("No code imports a framework that needs a library of its own", arguments: ["Charts", "MapKit", "StoreKit", "WebKit"])
    func imports(framework: String) throws {
        let package = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        var found: [String] = []
        for folder in ["Sources", "Example/FyreShowcase/Sources", "Example/FyreStarter/Sources"] {
            let files = try FileManager.default.subpathsOfDirectory(atPath: package.appending(path: folder).path).filter { $0.hasSuffix(".swift") }
            #expect(!files.isEmpty)
            found += try files.filter { file in
                let code = try String(contentsOf: package.appending(path: "\(folder)/\(file)"), encoding: .utf8)
                return try code.contains(Regex("(?m)^\\s*(@\\w+(\\(.*?\\))? )*(public |internal |private )?import (\\w+ )?\(framework)\\b"))
            }
        }
        #expect(found == [])
    }
}
#endif
