#if os(macOS)
import Foundation
import Testing

func bridgePackageRoot(filePath: String = #filePath) -> URL {
    if let root = ProcessInfo.processInfo.environment["FYRE_PACKAGE_ROOT"], !root.isEmpty {
        return URL(filePath: root, directoryHint: .isDirectory)
    }
    return URL(filePath: filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
}

/// `scripts/test-package.sh` writes one log file per suite or test into `package-test-logs`, which GitHub uploads as an artifact.
@Suite("Package test runner script")
struct PackageTestScriptTests {
    private static let script = bridgePackageRoot().appending(path: "scripts/test-package.sh").path

    /// Characters that GitHub's `actions/upload-artifact` forbids in uploaded file paths (plus path separators).
    private static let forbiddenCharacters = CharacterSet(charactersIn: "\":<>|*?\\/\r\n")

    /// A temporary `FYRE_TEST_BUILD_DIR` with a fake unpacked `swiftpm-testing-helper` so `scripts/test-package.sh` runs without Xcode builds.
    private struct FakeBuild {
        let root: URL
        let unpacked: URL
        let logs: URL
        let helper: URL

        init(helperScript: String) throws {
            root = FileManager.default.temporaryDirectory.appending(path: "fyre-test-package-\(UUID().uuidString)")
            unpacked = root.appending(path: "package-tests")
            logs = root.appending(path: "package-test-logs")
            helper = unpacked.appending(path: "swiftpm-testing-helper")
            let bundle = unpacked.appending(path: "FyreTCKTests.xctest/Contents/MacOS")
            try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
            try Data().write(to: bundle.appending(path: "FyreTCKTests"))
            try Data(helperScript.utf8).write(to: helper)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helper.path(percentEncoded: false))
        }

        func remove() {
            try? FileManager.default.removeItem(at: root)
        }

        func run(_ arguments: String..., extraEnvironment: [String: String] = [:]) async throws -> (code: Int32, output: String) {
            let output = Pipe(), process = Process()
            process.executableURL = URL(filePath: PackageTestScriptTests.script)
            process.arguments = arguments
            let stripped: Set<String> = [
                "FYRE_STOPS_AT", "FYRE_TEST_BUILD_DIR", "TESTS", "HELPER", "FRAMEWORKS", "LIBRARIES",
                "DYLD_FRAMEWORK_PATH", "DYLD_LIBRARY_PATH",
            ]
            var environment = ProcessInfo.processInfo.environment.filter { !stripped.contains($0.key) }
            environment["FYRE_TEST_BUILD_DIR"] = root.path(percentEncoded: false)
            for (key, value) in extraEnvironment { environment[key] = value }
            process.environment = environment
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = output
            process.standardError = output
            let (terminated, finish) = AsyncStream<Void>.makeStream()
            process.terminationHandler = { _ in finish.finish() }
            try process.run()
            nonisolated(unsafe) var written = Data()
            await onOwnThread {
                written = (try? output.fileHandleForReading.readToEnd()) ?? Data()
                try? output.fileHandleForReading.close()
            }
            for await _ in terminated {}
            return (process.terminationStatus, String(decoding: written, as: UTF8.self))
        }

        /// The logs of `run`, or those of `run-tests` for a suite.
        func logNames(of suite: String? = nil) throws -> [String] {
            try FileManager.default.contentsOfDirectory(atPath: folder(of: suite).path(percentEncoded: false)).sorted()
        }

        func folder(of suite: String?) -> URL {
            suite.map { root.appending(path: "package-test-logs-\($0)") } ?? logs
        }
    }

    @Test("run-tests sanitizes colons in overloaded and parameterized test names without collisions")
    func runTestsSanitizesColons() async throws {
        let helper = """
        #!/usr/bin/env bash
        set -euo pipefail
        if [[ "$*" == *"--list-tests"* ]]; then
          printf '%s\\n' \
            'FyreTCKTests.FyreTCKTests/addresses()/PageFixtureTests.swift:12:6' \
            'FyreTCKTests.FyreTCKTests/addresses()/PageFixtureTests.swift:198:6' \
            'FyreTCKTests.FyreTCKTests/eventNames()' \
            'FyreTCKTests.FyreTCKTests/savesOnMac(name:type:isAttachment:)'
          exit 0
        fi
        filter=""
        while (($# > 0)); do
          if [[ "$1" == "--filter" ]]; then filter="$2"; shift 2; else shift; fi
        done
        case "$filter" in
          '^FyreTCKTests\\.FyreTCKTests/addresses\\(\\)/PageFixtureTests\\.swift:12:6')
            echo '✔ Test run with 1 test in 1 suite passed after 0.01 seconds.'
            ;;
          '^FyreTCKTests\\.FyreTCKTests/addresses\\(\\)/PageFixtureTests\\.swift:198:6')
            echo '✘ Test "addresses()" failed after 0.01 seconds.'
            echo '✘ Test run with 1 test in 1 suite failed after 0.01 seconds.'
            exit 1
            ;;
          '^FyreTCKTests\\.FyreTCKTests/eventNames\\(\\)')
            echo '✔ Test run with 1 test in 1 suite passed after 0.01 seconds.'
            ;;
          '^FyreTCKTests\\.FyreTCKTests/savesOnMac\\(name:type:isAttachment:\\)')
            echo '✔ Test run with 1 test in 1 suite passed after 0.01 seconds.'
            ;;
          *)
            echo "error: unexpected filter: $filter"
            exit 1
            ;;
        esac
        """
        let build = try FakeBuild(helperScript: helper)
        defer { build.remove() }

        let result = try await build.run("run-tests", "FyreTCKTests.FyreTCKTests")
        let files = try build.logNames(of: "FyreTCKTests.FyreTCKTests")
        let failingLog = build.folder(of: "FyreTCKTests.FyreTCKTests").appending(path: "FyreTCKTests.FyreTCKTests.addresses().PageFixtureTests.swift_198_6.log")
            .path(percentEncoded: false)

        #expect(result.code == 1)
        #expect(files == [
            "FyreTCKTests.FyreTCKTests.addresses().PageFixtureTests.swift_12_6.log",
            "FyreTCKTests.FyreTCKTests.addresses().PageFixtureTests.swift_198_6.log",
            "FyreTCKTests.FyreTCKTests.eventNames().log",
            "FyreTCKTests.FyreTCKTests.savesOnMac(name_type_isAttachment_).log",
            "results.txt",
        ])
        for file in files {
            #expect(file.rangeOfCharacter(from: Self.forbiddenCharacters) == nil, "Invalid artifact filename: \(file)")
        }
        #expect(result.output.contains("PASS [FyreTCKTests.FyreTCKTests/addresses()/PageFixtureTests.swift:12:6]"))
        #expect(result.output.contains("PASS [FyreTCKTests.FyreTCKTests/eventNames()]"))
        #expect(result.output.contains("PASS [FyreTCKTests.FyreTCKTests/savesOnMac(name:type:isAttachment:)]"))
        #expect(result.output.contains("FAIL [FyreTCKTests.FyreTCKTests/addresses()/PageFixtureTests.swift:198:6], see \(failingLog)"))
        #expect(result.output.contains(#"✘ Test "addresses()" failed after 0.01 seconds."#))
    }

    @Test("one replaces every GitHub-forbidden filename character and uses that path for pass, fail, and timeout")
    func oneSanitizesAllForbiddenCharacters() async throws {
        let helper = """
        #!/usr/bin/env bash
        set -euo pipefail
        case "${FAKE_OUTCOME:-pass}" in
          pass)
            echo '✔ Test run with 1 test in 1 suite passed after 0.01 seconds.'
            ;;
          fail)
            echo 'error: simulated failure'
            exit 1
            ;;
          timeout)
            exit 124
            ;;
        esac
        """
        let build = try FakeBuild(helperScript: helper)
        defer { build.remove() }
        try FileManager.default.createDirectory(at: build.logs, withIntermediateDirectories: true)

        let baseEnvironment = [
            "TESTS": build.unpacked.path(percentEncoded: false),
            "HELPER": build.helper.path(percentEncoded: false),
            "FRAMEWORKS": build.unpacked.path(percentEncoded: false),
            "LIBRARIES": build.unpacked.path(percentEncoded: false),
        ]
        let weirdName = "FyreTCKTests.Suite/a\"b:c<d>e|f*g?h\\i\r\nj"
        let expectedFile = "FyreTCKTests.Suite.a_b_c_d_e_f_g_h_i__j.log"
        let expectedPath = build.logs.appending(path: expectedFile).path(percentEncoded: false)

        let pass = try await build.run("one", build.logs.path(percentEncoded: false), weirdName, extraEnvironment: baseEnvironment.merging(["FAKE_OUTCOME": "pass"]) { $1 })
        #expect(pass.code == 0)
        #expect(pass.output.contains("PASS [\(weirdName)]"))

        let fail = try await build.run("one", build.logs.path(percentEncoded: false), weirdName, extraEnvironment: baseEnvironment.merging(["FAKE_OUTCOME": "fail"]) { $1 })
        #expect(fail.code == 1)
        #expect(fail.output.contains("FAIL [\(weirdName)], see \(expectedPath)"))
        #expect(fail.output.contains("error: simulated failure"))

        let timeout = try await build.run("one", build.logs.path(percentEncoded: false), weirdName, extraEnvironment: baseEnvironment.merging(["FAKE_OUTCOME": "timeout"]) { $1 })
        #expect(timeout.code == 1)
        #expect(timeout.output.contains("NOT RUN [\(weirdName)]: the time was over after "))
        #expect(timeout.output.contains(", see \(expectedPath)"))

        let files = try build.logNames()
        #expect(files == [expectedFile])
        for file in files {
            #expect(file.rangeOfCharacter(from: Self.forbiddenCharacters) == nil, "Invalid artifact filename: \(file)")
        }
    }

    @Test("A failed suite names its failed tests, whichever sign Swift Testing prints", arguments: ["✘", "\u{100884}"])
    func namesFailedTests(sign: String) async throws {
        let build = try FakeBuild(helperScript: """
        #!/usr/bin/env bash
        cat <<'LOG'
        \(sign) Test "Nobody sees a window" recorded an issue at TestSupportTests.swift:236:9: Expectation failed: isHidden
        \(sign) Test "Nobody sees a window" failed after 30.026 seconds with 1 issue.
        ━ Test "An open window" recorded a known issue at TestSupportTests.swift:243:6: Issue recorded
        ━ Test "An open window" passed after 5.029 seconds with 1 known issue.
        ✔ Test "Events" passed after 0.017 seconds.
        ✔ Test "Clicks" passed after 0.017 seconds.
        ✔ Test "Keys" passed after 0.017 seconds.
        \(sign) Suite "Test support" failed after 36.213 seconds with 2 issues (including 1 known issue).
        ↳ The helpers of the other tests.
        \(sign) Test run with 5 tests in 1 suite failed after 36.351 seconds with 2 issues (including 1 known issue).
        LOG
        exit 1
        """)
        defer { build.remove() }
        let result = try await build.run("run", "FyreTCKTests.Suite")
        #expect(result.code == 1)
        #expect(result.output.contains(#"Test "Nobody sees a window" recorded an issue at TestSupportTests.swift:236:9: Expectation failed: isHidden"#))
        #expect(!result.output.contains("An open window"))
    }

    @Test("A suite that crashes shows the end of its log, which says what ran last")
    func showsEndAfterCrash() async throws {
        let build = try FakeBuild(helperScript: """
        #!/usr/bin/env bash
        echo '✘ Test "Earlier" recorded an issue at TypingTests.swift:10:5: Expectation failed'
        echo '✔ Test "Keys" passed after 0.017 seconds.'
        echo '◇ Test "Clicks" started.'
        echo 'Swift/Array.swift:42: Fatal error: Index out of range'
        exit 1
        """)
        defer { build.remove() }
        let result = try await build.run("run", "FyreTCKTests.Suite")
        #expect(result.code == 1)
        #expect(result.output.contains(#"Test "Earlier" recorded an issue"#))
        #expect(result.output.contains(#"Test "Clicks" started."#))
        #expect(result.output.contains("Fatal error: Index out of range"))
    }

    @Test("A suite with zero tests prints its log tail instead of hiding why it failed")
    func showsEndWhenZeroTestsRan() async throws {
        let build = try FakeBuild(helperScript: """
        #!/usr/bin/env bash
        echo '✔ Test run with 0 tests in 0 suites passed after 0.001 seconds.'
        exit 0
        """)
        defer { build.remove() }
        let result = try await build.run("run", "FyreTCKTests.EmptySuite")
        #expect(result.code == 1)
        #expect(result.output.contains("FAIL [FyreTCKTests.EmptySuite], see "))
        #expect(result.output.contains("Test run with 0 tests in 0 suites passed after 0.001 seconds."))
    }

    @Test("A teardown crash after passing or failing tests still prints the crash output")
    func showsEndAfterTeardownCrash() async throws {
        let afterPass = try FakeBuild(helperScript: """
        #!/usr/bin/env bash
        echo '✔ Test "Good" passed after 0.01 seconds.'
        echo '✔ Test run with 1 test in 1 suite passed after 0.01 seconds.'
        echo 'malloc: double free for ptr 0x1234'
        exit 134
        """)
        defer { afterPass.remove() }
        let passResult = try await afterPass.run("run", "FyreTCKTests.TeardownCrash")
        #expect(passResult.code == 1)
        #expect(passResult.output.contains("FAIL [FyreTCKTests.TeardownCrash], see "))
        #expect(passResult.output.contains("malloc: double free for ptr 0x1234"))

        let silentAbort = try FakeBuild(helperScript: """
        #!/usr/bin/env bash
        echo '✔ Test "Good" passed after 0.01 seconds.'
        echo '✔ Test run with 1 test in 1 suite passed after 0.01 seconds.'
        exit 134
        """)
        defer { silentAbort.remove() }
        let silentResult = try await silentAbort.run("run", "FyreTCKTests.SilentCrash")
        #expect(silentResult.code == 1)
        #expect(silentResult.output.contains("Test run with 1 test in 1 suite passed after 0.01 seconds."))
        #expect(silentResult.output.contains("exit code: 134"))

        let afterFailure = try FakeBuild(helperScript: """
        #!/usr/bin/env bash
        echo '✘ Test "Bad" recorded an issue at Suite.swift:10:5: Expectation failed'
        echo '✘ Test "Bad" failed after 0.01 seconds with 1 issue.'
        echo '✘ Test run with 1 test in 1 suite failed after 0.01 seconds with 1 issue.'
        echo 'malloc: double free for ptr 0x5678'
        exit 134
        """)
        defer { afterFailure.remove() }
        let failResult = try await afterFailure.run("run", "FyreTCKTests.FailTeardownCrash")
        #expect(failResult.code == 1)
        #expect(failResult.output.contains(#"Test "Bad" recorded an issue"#))
        #expect(failResult.output.contains("malloc: double free for ptr 0x5678"))
    }

    @Test("run-tests without a suite argument prints usage instead of an unbound variable error")
    func runTestsRequiresSuiteArgument() async throws {
        let build = try FakeBuild(helperScript: "#!/usr/bin/env bash\nexit 0\n")
        defer { build.remove() }

        let missing = try await build.run("run-tests")
        #expect(missing.code == 1)
        #expect(missing.output.contains("Usage:"))
        #expect(missing.output.contains("run-tests SUITE"))
        #expect(!missing.output.contains("unbound variable"))

        let empty = try await build.run("run-tests", "")
        #expect(empty.code == 1)
        #expect(empty.output.contains("Usage:"))
        #expect(!empty.output.contains("unbound variable"))
    }

    @Test("A suite that hangs shows the end of its log, which says what was running")
    func showsEndAfterHang() async throws {
        let build = try FakeBuild(helperScript: """
        #!/usr/bin/env bash
        echo '✔ Test "Keys" passed after 0.017 seconds.'
        echo '◇ Test "Stuck" started.'
        echo 'NOT RUN: stopped after 1200 s: fake'
        exit 124
        """)
        defer { build.remove() }
        let result = try await build.run("run", "FyreTCKTests.Suite")
        #expect(result.code == 1)
        #expect(result.output.contains("NOT RUN [FyreTCKTests.Suite]:"))
        #expect(result.output.contains(#"Test "Stuck" started."#))
    }

    @Test("The logs of a run stay when the tests of one suite run after it")
    func keepsLogsOfEarlierRun() async throws {
        let build = try FakeBuild(helperScript: """
        #!/usr/bin/env bash
        if [[ "$*" == *"--list-tests"* ]]; then echo 'FyreTCKTests.Suite/first()'; exit 0; fi
        echo '✔ Test run with 1 test in 1 suite passed after 0.01 seconds.'
        """)
        defer { build.remove() }
        #expect(try await build.run("run", "FyreTCKTests.Suite").code == 0)
        #expect(try await build.run("run-tests", "FyreTCKTests.Suite").code == 0)
        #expect(try build.logNames().contains("FyreTCKTests.Suite.log"))
    }

    @Test("Runs pass FYRE_PACKAGE_ROOT pointing at the active checkout for unpacked test bundles")
    func exportsPackageRootForUnpackedRuns() async throws {
        let marker = FileManager.default.temporaryDirectory.appending(path: "fyre-root-marker-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: marker) }
        let helper = """
        #!/usr/bin/env bash
        printf '%s' "${FYRE_PACKAGE_ROOT:-}" > "\(marker.path(percentEncoded: false))"
        echo "Test run with 1 test in 1 suite passed after 0.001 seconds."
        """
        let build = try FakeBuild(helperScript: helper)
        defer { build.remove() }
        try FileManager.default.createDirectory(at: build.logs, withIntermediateDirectories: true)

        let env = [
            "TESTS": build.unpacked.path(percentEncoded: false),
            "HELPER": build.helper.path(percentEncoded: false),
            "FRAMEWORKS": build.unpacked.path(percentEncoded: false),
            "LIBRARIES": build.unpacked.path(percentEncoded: false),
        ]
        let result = try await build.run("one", build.logs.path(percentEncoded: false), "FyreTCKTests.Suite", extraEnvironment: env)
        #expect(result.code == 0)
        let exportedRoot = try String(contentsOf: marker, encoding: .utf8)
        #expect(URL(filePath: exportedRoot, directoryHint: .isDirectory).standardizedFileURL == bridgePackageRoot().standardizedFileURL)
    }
}
#endif
