#if os(macOS) && DEBUG
import Foundation
import Testing

/// `Tests/PublicAPI` lists everything that an app can use, one declaration in each line. So nobody makes something public by accident.
/// A release has less of it, because it has no developer tools.
@Suite("The public API")
struct PublicAPITests {
    /// After a change on purpose, `FYRE_WRITE_PUBLIC_API=1 swift test --filter PublicAPITests` writes the lists again.
    private static let writes = ProcessInfo.processInfo.environment["FYRE_WRITE_PUBLIC_API"] != nil

    @Test("The compiler exports what the list says", .enabled(if: compiler != nil), arguments: [
        "FyreBridge", "FyreCraneMock", "FyreSwiftUI", "FyreLocation", "FyreMotion", "FyreNotifications",
    ])
    func declarations(module: String) async throws {
        let output = FileManager.default.temporaryDirectory.appending(path: "\(module)-\(UUID()).swift")
        defer { try? FileManager.default.removeItem(at: output) }
        try await Self.printInterface(of: module, to: output)
        let exported = Self.declarations(in: try String(contentsOf: output, encoding: .utf8))
        #expect(!exported.isEmpty)

        let list = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "PublicAPI/\(module).txt")
        if Self.writes { return try (exported.joined(separator: "\n") + "\n").write(to: list, atomically: true, encoding: .utf8) }
        let listed = try String(contentsOf: list, encoding: .utf8).split(separator: "\n").map(String.init)
        let added = Set(exported).subtracting(listed).sorted(), removed = Set(listed).subtracting(exported).sorted()
        #expect(added.isEmpty, "This is public now, and not in \(module).txt")
        #expect(removed.isEmpty, "This is in \(module).txt, and not public any more")
    }

    // MARK: - The Compiler

    private final class Anchor {}

    /// The modules are next to this test bundle.
    private static let products = Bundle(for: Anchor.self).bundleURL.deletingLastPathComponent()

    /// The folder of Xcode, if it is there and has made these modules.
    private static let compiler: URL? = {
        let output = Pipe(), process = Process()
        process.executableURL = URL(filePath: "/usr/bin/xcode-select")
        process.arguments = ["--print-path"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil, let path = try? output.fileHandleForReading.readToEnd() else { return nil }
        try? output.fileHandleForReading.close()
        let xcode = URL(filePath: String(decoding: path, as: UTF8.self).trimmingCharacters(in: .newlines))
        let needed = [xcode.appending(path: tool), products.appending(path: "FyreBridge.swiftmodule")]
        return needed.allSatisfy { FileManager.default.fileExists(atPath: $0.path) } ? xcode : nil
    }()

    private static let tool = "Toolchains/XcodeDefault.xctoolchain/usr/bin/swift-synthesize-interface"

    private static func printInterface(of module: String, to output: URL) async throws {
        let xcode = try #require(compiler)
        #if arch(arm64)
        let target = "arm64-apple-macos26.0"
        #else
        let target = "x86_64-apple-macos26.0"
        #endif
        let process = Process()
        process.executableURL = xcode.appending(path: tool)
        process.arguments = [
            "-module-name", module, "-target", target, "-o", output.path,
            "-sdk", xcode.appending(path: "Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk").path,
            "-I", products.path, "-I", products.appending(path: "include").path,
            // The first run fills this folder, which takes a minute.
            "-module-cache-path", products.deletingLastPathComponent().appending(path: "PublicAPI-ModuleCache").path,
        ]
        process.standardInput = FileHandle.nullDevice
        let (terminated, finish) = AsyncStream<Void>.makeStream()
        process.terminationHandler = { _ in finish.finish() }
        try process.run()
        for await _ in terminated {}
        try #require(process.terminationStatus == 0)
    }

    // MARK: - Its Text

    /// Turns the text of the compiler, which looks like Swift code, into lines such as `FyreEngine: func start() async throws`.
    private static func declarations(in interface: String) -> [String] {
        var lines: [String] = []
        /// The types around the line, from the outside.
        var types: [String] = []
        var attributes = ""
        for line in interface.split(separator: "\n") {
            var line = line.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("//") || line.hasPrefix("import ") || line == "deinit" { continue }
            if line == "}" {
                types.removeLast()
                continue
            }
            // An attribute can stand in a line of its own.
            if line.wholeMatch(of: /(@\w+(\([^()]*\))?\s*)+/) != nil {
                attributes += line + " "
                continue
            }
            let hasMembers = line.hasSuffix(" {")
            if hasMembers { line.removeLast(2) }
            line = (attributes + line).replacing(/\b(public |Fyre(Bridge|CraneMock|SwiftUI|Location|Motion|Notifications)\.(?=\w))/, with: "")
            attributes = ""
            if hasMembers, let type = line.firstMatch(of: /\b(?:class|struct|enum|protocol|actor|extension) ([\w.]+)/) {
                types.append(String(type.1))
                // An extension without a protocol says nothing that its members do not say.
                if line.contains("extension "), !line.contains(":") { continue }
            }
            lines.append((types.isEmpty ? "" : types.joined(separator: ".") + ": ") + line)
        }
        return Set(lines).sorted()
    }
}
#endif
