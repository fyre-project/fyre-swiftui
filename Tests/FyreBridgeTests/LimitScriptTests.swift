#if os(macOS)
import Foundation
import Testing

/// Every part of the daily tests runs in `scripts/limit.sh`. What it leaves behind takes the processors from the parts after it.
@Suite("Time limits of the scripts")
struct LimitScriptTests {
    private static let script = bridgePackageRoot().appending(path: "scripts/limit.sh").path

    /// Spawns a `sleep 300` child in a process group of its own (as SwiftPM does) and prints its PID once moved.
    private static let separateGroupSleepCommand = [
        "/usr/bin/perl", "-MPOSIX=setpgid", "-e",
        #"$|=1; my $p = fork; if (!$p) { setpgid(0, 0); print "$$\n"; exec("sleep", "300"); } waitpid($p, 0);"#,
    ]

    /// Returns the exit code, and all that the script and its commands have written. As long as one of them runs, this waits.
    private static func limit(
        _ arguments: String...,
        stopsAt: Int? = nil,
        environment extraEnvironment: [String: String] = [:],
        input: Data? = nil
    ) async throws -> (code: Int32, output: String) {
        try await Self.limit(arguments, stopsAt: stopsAt, environment: extraEnvironment, input: input)
    }

    private static func limit(
        _ arguments: [String],
        stopsAt: Int? = nil,
        environment extraEnvironment: [String: String] = [:],
        input: Data? = nil
    ) async throws -> (code: Int32, output: String) {
        let output = Pipe(), process = Process()
        process.executableURL = URL(filePath: script)
        process.arguments = arguments
        // These tests can run in a limit, too.
        var environment = ProcessInfo.processInfo.environment.filter { $0.key != "FYRE_STOPS_AT" }
        for (key, value) in extraEnvironment { environment[key] = value }
        if let stopsAt { environment["FYRE_STOPS_AT"] = "\(stopsAt)" }
        process.environment = environment
        process.standardOutput = output
        process.standardError = output
        let inputPipe: Pipe?
        if input != nil {
            let pipe = Pipe()
            process.standardInput = pipe
            inputPipe = pipe
        }
        else {
            process.standardInput = FileHandle.nullDevice
            inputPipe = nil
        }
        let (terminated, finish) = AsyncStream<Void>.makeStream()
        process.terminationHandler = { _ in finish.finish() }
        try process.run()
        if let input, let inputPipe {
            try inputPipe.fileHandleForWriting.write(contentsOf: input)
            try inputPipe.fileHandleForWriting.close()
        }
        nonisolated(unsafe) var written = Data()
        await onOwnThread {
            written = (try? output.fileHandleForReading.readToEnd()) ?? Data()
            try? output.fileHandleForReading.close()
        }
        for await _ in terminated {}
        return (process.terminationStatus, String(decoding: written, as: UTF8.self))
    }

    @Test("A command that ends in time keeps its output, stdin, and exit code")
    func inTime() async throws {
        let result = try await Self.limit("5m", "bash", "-c", "echo done; exit 3")
        #expect(result.code == 3)
        #expect(result.output == "done\n")

        let echoed = try await Self.limit("5m", "cat", input: Data("from stdin\n".utf8))
        #expect(echoed.code == 0)
        #expect(echoed.output == "from stdin\n")

        let signaled = try await Self.limit("5m", "bash", "-c", "kill -KILL $$")
        #expect(signaled.code == 137)
    }

    @Test("A command that takes too long is not run, and nothing that it has started goes on")
    func tooLong() async throws {
        // As in SwiftPM, the second one is in a process group of its own.
        let result = try await Self.limit(["2s"] + Self.separateGroupSleepCommand)
        #expect(result.code == 124)
        let lines = result.output.split(separator: "\n")
        #expect(lines.last?.hasPrefix("NOT RUN") == true)
        let started = try #require(lines.first.flatMap { pid_t($0) })
        #expect(kill(started, 0) == -1 && errno == ESRCH)
    }

    @Test("What goes on without its parent ends with the time, too", arguments: ["", "setpgid(0, 0);"])
    func withoutParent(ownGroup: String) async throws {
        // The process in the middle ends at once, so nothing leads from the command to the last one any more.
        let result = try await Self.limit([
            "2s", "/usr/bin/perl", "-MPOSIX=setpgid,_exit", "-e", """
            $| = 1;
            if (!fork) {
                my $p = fork;
                if (!$p) { \(ownGroup) open(STDOUT, ">/dev/null"); open(STDERR, ">/dev/null"); exec("sleep", "300"); }
                print "$p\n";
                _exit(0);
            }
            wait;
            exec("sleep", "300");
            """,
        ])
        #expect(result.code == 124)
        let started = try #require(result.output.split(separator: "\n").first.flatMap { pid_t($0) })
        #expect(kill(started, 0) == -1 && errno == ESRCH)
        kill(started, SIGKILL)
    }

    @Test("A limit inside of another one ends earlier than that one, or does not begin")
    func nested() async throws {
        let now = Int(Date.now.timeIntervalSince1970)
        let around = try await Self.limit("1000s", "bash", "-c", "echo $FYRE_STOPS_AT")
        #expect(around.code == 0)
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

    @Test("Many fast commands in parallel produce no job-control noise and leave no timer behind")
    func concurrentFastCommandsLeaveCleanOutputAndNoTimers() async throws {
        var paths = ["/bin:/usr/bin"]
        if FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/bash") {
            paths.append("/opt/homebrew/bin:/usr/bin:/bin")
        }
        try await withThrowingTaskGroup(of: (String, Int32, String).self) { group in
            for path in paths {
                for _ in 0..<24 {
                    group.addTask {
                        let result = try await Self.limit(
                            "7391s", "bash", "-c", "echo done; exit 3",
                            environment: ["PATH": path]
                        )
                        return (path, result.code, result.output)
                    }
                }
            }
            for try await (path, code, output) in group {
                #expect(code == 3, "PATH=\(path) returned code \(code), output: \(output)")
                #expect(output == "done\n", "PATH=\(path) polluted output: \(output)")
            }
        }

        let check = Process(), out = Pipe()
        check.executableURL = URL(filePath: "/usr/bin/pgrep")
        check.arguments = ["-f", "^sleep 7391$"]
        check.standardInput = FileHandle.nullDevice
        check.standardOutput = out
        check.standardError = out
        let (checkDone, finishCheck) = AsyncStream<Void>.makeStream()
        check.terminationHandler = { _ in finishCheck.finish() }
        try check.run()
        nonisolated(unsafe) var leaked = Data()
        await onOwnThread {
            leaked = (try? out.fileHandleForReading.readToEnd()) ?? Data()
            try? out.fileHandleForReading.close()
        }
        for await _ in checkDone {}
        #expect(check.terminationStatus == 1, "Leaked timer sleep process(es): \(String(decoding: leaked, as: UTF8.self))")
    }

    @Test("Works even when started with SIGINT ignored and without DEVELOPER_DIR")
    func worksWhenStartedWithIgnoredInterruptAndMissingDeveloperDir() async throws {
        let output = Pipe(), process = Process()
        process.executableURL = URL(filePath: "/bin/bash")
        process.arguments = ["-c", "\"$1\" 1s sleep 300 & wait \"$!\"", "_", Self.script]
        var environment = ProcessInfo.processInfo.environment.filter { $0.key != "FYRE_STOPS_AT" }
        environment["DEVELOPER_DIR"] = "/Applications/DoesNotExist.app/Contents/Developer"
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = output
        let (terminated, finish) = AsyncStream<Void>.makeStream()
        process.terminationHandler = { _ in finish.finish() }
        let startedAt = ContinuousClock.now
        try process.run()
        nonisolated(unsafe) var written = Data()
        await onOwnThread {
            written = (try? output.fileHandleForReading.readToEnd()) ?? Data()
            try? output.fileHandleForReading.close()
        }
        for await _ in terminated {}
        let elapsed = ContinuousClock.now - startedAt
        let text = String(decoding: written, as: UTF8.self)
        #expect(process.terminationStatus == 124)
        #expect(text.split(separator: "\n").last?.hasPrefix("NOT RUN") == true, "Unexpected output: \(text)")
        // If SIGINT had stayed ignored, stop_command would stall for the full 90-second grace period.
        #expect(elapsed < .seconds(15), "Took \(elapsed); SIGINT was likely ignored by the child")
    }

    @Test("SIGTERM stops the command and descendants in other process groups")
    func forwardsTermToCommandAndDescendants() async throws {
        let output = Pipe(), process = Process()
        process.executableURL = URL(filePath: Self.script)
        process.arguments = ["5m"] + Self.separateGroupSleepCommand
        process.environment = ProcessInfo.processInfo.environment.filter { $0.key != "FYRE_STOPS_AT" }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = output
        let (terminated, finish) = AsyncStream<Void>.makeStream()
        process.terminationHandler = { _ in finish.finish() }
        try process.run()
        nonisolated(unsafe) var firstLine = Data()
        await onOwnThread {
            let reader = output.fileHandleForReading
            while !firstLine.contains(UInt8(ascii: "\n")) {
                let chunk = reader.availableData
                if chunk.isEmpty { break }
                firstLine.append(chunk)
            }
            kill(process.processIdentifier, SIGTERM)
            _ = try? reader.readToEnd()
            try? reader.close()
        }
        for await _ in terminated {}
        let pidText = String(decoding: firstLine, as: UTF8.self).split(separator: "\n").first.map(String.init)
        let started = try #require(pidText.flatMap { pid_t($0) })
        #expect(process.terminationStatus == 130)
        #expect(kill(started, 0) == -1 && errno == ESRCH)
    }
}
#endif
