#if os(macOS)
import Foundation
import Testing

/// What `scripts/test-simulators.sh` decides, with a pretended `xcrun` that knows other simulators than this Mac.
@Suite("Simulator test script")
struct SimulatorScriptTests {
    private static let script = bridgePackageRoot().appending(path: "scripts/test-simulators.sh").path

    /// Runs commands that can use the functions of the script.
    private static func bash(_ commands: String, xcrun answer: String = "{}", environment: [String: String] = [:]) async throws -> String {
        let folder = try ScratchFolder()
        defer { folder.remove() }
        try folder.write(answer, to: "answer.json")
        try folder.write(#"""
        #!/bin/bash
        case "$*" in
          "simctl create"*) printf '%s|' "${@:3}" ;;
          *) cat "$(dirname "$0")/answer.json" ;;
        esac
        """#, to: "xcrun", isProgram: true)
        let result = try await runProcess(
            "/bin/bash", "-c", "source \"$1\"\n\(commands)", "bash", script, tools: folder.url, environment: environment
        )
        #expect(result.code == 0, "\(result.output)")
        return result.output.trimmingCharacters(in: .newlines)
    }

    private static func devices(_ systems: [String: [(udid: String, name: String, isOn: Bool)]]) -> String {
        let lists = systems.map { system, devices in
            let list = devices.map { #"{"udid":"\#($0.udid)","name":"\#($0.name)","isAvailable":true,"state":"\#($0.isOn ? "Booted" : "Shutdown")"}"# }
            return "\"com.apple.CoreSimulator.SimRuntime.\(system)\":[\(list.joined(separator: ","))]"
        }
        return #"{"devices":{\#(lists.joined(separator: ","))}}"#
    }

    @Test("The newest system comes first, and a simulator that is on only among equals")
    func newestSystem() async throws {
        let old = Self.devices([
            "iOS-26-5": [("OLD", "iPhone 17 Pro", true)],
            "iOS-27-3": [("PLAIN", "iPhone 17", true), ("PRO", "iPhone 18 Pro", false)],
        ])
        #expect(try await Self.bash("resolve_simulator ios", xcrun: old) == "PRO|iPhone 18 Pro|iOS|27.3")
        let equal = Self.devices(["iOS-27-3": [("ON", "iPhone 18 Pro", true), ("OFF", "iPhone 18 Pro Max", false)]])
        #expect(try await Self.bash("resolve_simulator ios", xcrun: equal) == "ON|iPhone 18 Pro|iOS|27.3")
        // Whoever names a system or a simulator gets that one.
        #expect(try await Self.bash("resolve_simulator ios 'iPhone@26.5'", xcrun: old) == "OLD|iPhone 17 Pro|iOS|26.5")
    }

    @Test("An iPad has the system iOS, and only an iPad counts as one")
    func iPad() async throws {
        let devices = Self.devices(["iOS-27-3": [("PHONE", "iPhone 18 Pro", true), ("PAD", "iPad Pro 11-inch (M5)", false), ("MINI", "iPad mini (A20 Pro)", false)]])
        #expect(try await Self.bash("resolve_simulator ipados", xcrun: devices) == "PAD|iPad Pro 11-inch (M5)|iOS|27.3")

        let runtimes = #"""
        {"runtimes":[
          {"platform":"iOS","version":"27.3","identifier":"new","supportedDeviceTypes":[]},
          {"platform":"iOS","version":"26.5","identifier":"old","supportedDeviceTypes":[
            {"name":"iPhone 17","identifier":"plain-phone","productFamily":"iPhone"},
            {"name":"iPhone 17 Pro","identifier":"phone","productFamily":"iPhone"},
            {"name":"iPad mini (A20 Pro)","identifier":"mini","productFamily":"iPad"},
            {"name":"iPad Pro 11-inch (M5)","identifier":"pad","productFamily":"iPad"}]}
        ]}
        """#
        #expect(try await Self.bash("create_oldest_simulator ipados", xcrun: runtimes) == "iPad Pro 11-inch (M5)|pad|old|")
        #expect(try await Self.bash("create_oldest_simulator ios", xcrun: runtimes) == "iPhone 17 Pro|phone|old|")
    }

    @Test("Each suite for the iPad exists, and one that has gone is not run")
    func suitesForIPad() async throws {
        let suites = try await Self.bash(#"printf '%s\n' "${IPAD_SUITES[@]}""#).split(separator: "\n").map(String.init)
        #expect(suites.contains("AttributeReferenceTests"))
        let project = try String(
            contentsOf: bridgePackageRoot().appending(path: "Example/FyreShowcase/FyreShowcase.xcodeproj/project.pbxproj"), encoding: .utf8
        )
        let showcase = try String(
            contentsOf: bridgePackageRoot().appending(path: "Example/FyreShowcase/Tests/FyreShowcaseSimulatorTests.swift"), encoding: .utf8
        )
        for suite in suites {
            #expect(project.contains("/* \(suite).swift in Sources */") || showcase.contains("struct \(suite) {"), "\(suite)")
        }

        let listed = "FyreShowcaseTests/HoldTests 8\nFyreShowcaseTests/ShapeTests 17"
        let chosen = try await Self.bash("printf '\(listed)\n' | choose_suites FyreShowcaseTests/HoldTests FyreShowcaseTests/GoneTests")
        #expect(chosen == "FyreShowcaseTests/HoldTests 8\nFyreShowcaseTests/GoneTests 1")
    }

    @Test("The end of a failed build or test run names the tests that failed", arguments: ["✘", "\u{100884}"])
    func failedTests(sign: String) async throws {
        let folder = try ScratchFolder()
        defer { folder.remove() }
        let passed = (1...60).map { #"✔ Test "Number \#($0)" passed after 0.1 seconds."# }.joined(separator: "\n")
        try folder.write("""
        \(sign) Test "Keys" recorded an issue at TypingTests.swift:12:9: Expectation failed: isReady
        \(sign) Test "Keys" failed after 0.2 seconds with 1 issue.
        \(passed)
        """, to: "test.log")
        let summary = try await Self.bash("print_failure_summary \"$LOG\"", environment: ["LOG": folder.url.appending(path: "test.log").path(percentEncoded: false)])
        #expect(summary.contains(#"Test "Keys" recorded an issue at TypingTests.swift:12:9: Expectation failed: isReady"#))
        #expect(!summary.contains("Number"))
    }

    @Test("A simulator crash, hang, or build error names the test or compiler error")
    func crashHangAndBuildErrors() async throws {
        let folder = try ScratchFolder()
        defer { folder.remove() }
        let passed = (1...50).map { #"✔ Test "Number \#($0)" passed after 0.1 seconds."# }.joined(separator: "\n")

        try folder.write("""
        \(passed)
        ◇ Test "Push" started.
        Restarting after unexpected exit, crash, or test timeout in FyreShowcaseTests.StackTests/push(); summary will include totals from previous launches.
        ** TEST FAILED **
        """, to: "crash.log")
        let crash = try await Self.bash("print_failure_summary \"$LOG\"", environment: ["LOG": folder.url.appending(path: "crash.log").path(percentEncoded: false)])
        #expect(crash.contains("FyreShowcaseTests.StackTests/push()"))

        try folder.write("""
        \(passed)
        Test "Waits" exceeded execution time allowance of 120.0 seconds.
        ** TEST FAILED **
        """, to: "hang.log")
        let hang = try await Self.bash("print_failure_summary \"$LOG\"", environment: ["LOG": folder.url.appending(path: "hang.log").path(percentEncoded: false)])
        #expect(hang.contains(#"Test "Waits" exceeded execution time allowance"#))

        try folder.write("""
        CompileSwift normal arm64
        Sources/Example.swift:12:5: error: cannot find 'missing' in scope
        ** BUILD FAILED **
        """, to: "build.log")
        let build = try await Self.bash("print_failure_summary \"$LOG\"", environment: ["LOG": folder.url.appending(path: "build.log").path(percentEncoded: false)])
        #expect(build.contains("Sources/Example.swift:12:5: error: cannot find 'missing' in scope"))
    }

    @Test("A part that times out after an earlier failure still names the hanging test")
    func timeoutAfterEarlierFailure() async throws {
        let folder = try ScratchFolder()
        defer { folder.remove() }
        let passed = (1...50).map { #"✔ Test "Number \#($0)" passed after 0.1 seconds."# }.joined(separator: "\n")
        try folder.write("""
        #!/bin/bash
        cat <<'LOG'
        ✘ Test "Earlier" recorded an issue at TypingTests.swift:12:9: Expectation failed: isReady
        ✘ Test "Earlier" failed after 0.2 seconds with 1 issue.
        \(passed)
        ◇ Test "Stuck" started.
        NOT RUN: stopped after 1800 s: xcodebuild
        LOG
        exit 124
        """, to: "xcodebuild", isProgram: true)
        let result = try await runProcess(
            "/bin/bash", "-c",
            #"source "$1"; LOG_DIR="$2"; run_scheme "iOS" FyreShowcase "platform=iOS Simulator,id=U" part "" 1 100"#,
            "bash", Self.script, folder.url.path(percentEncoded: false),
            tools: folder.url
        )
        #expect(result.code == 1)
        #expect(result.output.contains(#"Test "Earlier" recorded an issue at TypingTests.swift:12:9"#))
        #expect(result.output.contains(#"Test "Stuck" started."#))
        #expect(!result.output.contains(#"Test "Number 1" passed"#))
    }

    @Test("A part that times out after an earlier XCTest failure prints both the failed and hanging tests")
    func timeoutAfterEarlierXCTestFailure() async throws {
        let folder = try ScratchFolder()
        defer { folder.remove() }
        let passed = (1...6).map { "Test Case '-[FyreShowcaseUITests.ButtonsUITests testPass\($0)]' passed (0.100 seconds)." }
            .joined(separator: "\n")
        try folder.write("""
        #!/bin/bash
        cat <<'LOG'
        Test Case '-[FyreShowcaseUITests.ButtonsUITests testTap]' failed (4.123 seconds).
        \(passed)
        Test Case '-[FyreShowcaseUITests.ButtonsUITests testHang]' started.
        NOT RUN: stopped after 1800 s: xcodebuild
        LOG
        exit 124
        """, to: "xcodebuild", isProgram: true)
        let result = try await runProcess(
            "/bin/bash", "-c",
            #"source "$1"; LOG_DIR="$2"; run_scheme "iOS, UI tests" FyreShowcaseUITests "platform=iOS Simulator,id=U" ui "" 1 15"#,
            "bash", Self.script, folder.url.path(percentEncoded: false),
            tools: folder.url
        )
        #expect(result.code == 1)
        #expect(result.output.contains("Test Case '-[FyreShowcaseUITests.ButtonsUITests testTap]' failed (4.123 seconds)."))
        #expect(result.output.contains("Test Case '-[FyreShowcaseUITests.ButtonsUITests testHang]' started."))
        #expect(!result.output.contains("testPass1"))
    }

    @Test("A part that times out after an earlier crash prints both the crashing and hanging tests")
    func timeoutAfterEarlierCrash() async throws {
        let folder = try ScratchFolder()
        defer { folder.remove() }
        let passed = (1...6).map { #"✔ Test "Pass \#($0)" passed after 0.1 seconds."# }.joined(separator: "\n")
        try folder.write("""
        #!/bin/bash
        cat <<'LOG'
        Restarting after unexpected exit, crash, or test timeout in FyreShowcaseTests.StackTests/push(); summary will include totals from previous launches.
        \(passed)
        ◇ Test "Stuck" started.
        NOT RUN: stopped after 1800 s: xcodebuild
        LOG
        exit 124
        """, to: "xcodebuild", isProgram: true)
        let result = try await runProcess(
            "/bin/bash", "-c",
            #"source "$1"; LOG_DIR="$2"; run_scheme "iOS" FyreShowcase "platform=iOS Simulator,id=U" part "" 1 100"#,
            "bash", Self.script, folder.url.path(percentEncoded: false),
            tools: folder.url
        )
        #expect(result.code == 1)
        #expect(result.output.contains("Restarting after unexpected exit, crash, or test timeout in FyreShowcaseTests.StackTests/push()"))
        #expect(result.output.contains(#"Test "Stuck" started."#))
        #expect(!result.output.contains(#"Test "Pass 1" passed"#))
    }

    @Test("A part that times out without earlier failures shows only the log tail")
    func timeoutWithoutEarlierFailure() async throws {
        let folder = try ScratchFolder()
        defer { folder.remove() }
        let passed = (1...20).map { #"✔ Test "Pass \#($0)" passed after 0.1 seconds."# }.joined(separator: "\n")
        try folder.write("""
        #!/bin/bash
        cat <<'LOG'
        \(passed)
        ◇ Test "Stuck" started.
        NOT RUN: stopped after 1800 s: xcodebuild
        LOG
        exit 124
        """, to: "xcodebuild", isProgram: true)
        let result = try await runProcess(
            "/bin/bash", "-c",
            #"source "$1"; LOG_DIR="$2"; run_scheme "iOS" FyreShowcase "platform=iOS Simulator,id=U" part "" 1 100"#,
            "bash", Self.script, folder.url.path(percentEncoded: false),
            tools: folder.url
        )
        #expect(result.code == 1)
        #expect(result.output.contains(#"Test "Stuck" started."#))
        #expect(!result.output.contains(#"Test "Pass 1" passed"#))
    }
}
#endif
