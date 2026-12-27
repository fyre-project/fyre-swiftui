#if os(macOS)
import Foundation
import Testing

/// Every part of the daily tests runs in `scripts/limit.sh`. What it leaves behind takes the processors from the parts after it.
@Suite("Time limits of the scripts")
struct LimitScriptTests {
    private static let script = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appending(path: "scripts/limit.sh").path

    /// Returns the exit code, and all that the script and its commands have written. As long as one of them runs, this waits.
    private static func limit(_ arguments: String..., stopsAt: Int? = nil) async throws -> (code: Int32, output: String) {
        let output = Pipe(), process = Process()
        process.executableURL = URL(filePath: script)
        process.arguments = arguments
        // These tests can run in a limit, too.
        process.environment = ProcessInfo.processInfo.environment.filter { $0.key != "FYRE_STOPS_AT" }
        if let stopsAt { process.environment?["FYRE_STOPS_AT"] = "\(stopsAt)" }
        process.standardOutput = output
        process.standardError = output
        try process.run()
        nonisolated(unsafe) var written = Data()
        await onOwnThread {
            written = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
        }
        return (process.terminationStatus, String(decoding: written, as: UTF8.self))
    }

    @Test("A command that ends in time keeps its output and its exit code")
    func inTime() async throws {
        let result = try await Self.limit("5m", "bash", "-c", "echo done; exit 3")
        #expect(result == (3, "done\n"))
    }

    @Test("A command that takes too long is not run, and nothing that it has started goes on")
    func tooLong() async throws {
        // As in SwiftPM, the second one is in a process group of its own.
        let result = try await Self.limit("2s", "bash", "-c", "set -m; sleep 300 & echo $!; wait")
        #expect(result.code == 124)
        let lines = result.output.split(separator: "\n")
        #expect(lines.last?.hasPrefix("NOT RUN") == true)
        let started = try #require(lines.first.flatMap { pid_t($0) })
        #expect(kill(started, 0) == -1 && errno == ESRCH)
    }

    @Test("A limit inside of another one ends earlier than that one, or does not begin")
    func nested() async throws {
        let now = Int(Date.now.timeIntervalSince1970)
        let around = try await Self.limit("1000s", "bash", "-c", "echo $FYRE_STOPS_AT")
        let stopsAt = try #require(Int(around.output.trimmingCharacters(in: .newlines)))
        #expect(stopsAt >= now + 900)
        #expect(stopsAt <= Int(Date.now.timeIntervalSince1970) + 900)

        let stopped = try await Self.limit("5m", "bash", "-c", "echo begins; sleep 300", stopsAt: Int(Date.now.timeIntervalSince1970) + 3)
        #expect(stopped.code == 124)
        #expect(stopped.output.split(separator: "\n").last?.hasPrefix("NOT RUN") == true)
        let late = try await Self.limit("5m", "echo", "begins", stopsAt: now)
        #expect(late.code == 124)
        #expect(late.output.split(separator: "\n").map { $0.prefix(7) } == ["NOT RUN"])
    }
}
#endif
