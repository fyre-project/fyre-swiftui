#if os(macOS)
import Foundation
import Testing

/// What the files in `.github/workflows` do, tried without GitHub.
@Suite("Workflows on GitHub")
struct WorkflowTests {
    private static func workflow(_ name: String) throws -> String {
        try String(contentsOf: bridgePackageRoot().appending(path: ".github/workflows/\(name)"), encoding: .utf8)
    }

    /// The commands of the first `run: |` after `start`, as GitHub gives them to bash.
    private static func commands(in workflow: String, after start: String) throws -> String {
        let place = try #require(workflow.range(of: start))
        let lines = workflow[place.lowerBound...].split(separator: "\n", omittingEmptySubsequences: false)
            .drop { !$0.hasSuffix("run: |") }.dropFirst()
        let indent = try #require(lines.first).prefix { $0 == " " }
        return lines.prefix { $0.hasPrefix(indent) || $0.isEmpty }.map { $0.dropFirst(indent.count) }.joined(separator: "\n") + "\n"
    }

    // MARK: Starting jobs again

    /// A job of a run on GitHub. Its steps have the conclusions that GitHub gives them.
    struct Job {
        var id: Int
        var name = "iOS"
        var conclusion = "failure"
        /// GitHub never says how a step ended if the connection was lost while it ran.
        var steps: [String?] = []
        var completedAt = "2026-12-31T02:00:00Z"
        var note: String?

        var json: String {
            let steps = steps.map { #"{"name":"step","conclusion":\#($0.map { "\"\($0)\"" } ?? "null")}"# }.joined(separator: ",")
            return #"{"id":\#(id),"name":"\#(name)","conclusion":"\#(conclusion)","completed_at":"\#(completedAt)","steps":[\#(steps)]}"#
        }
    }

    static let gotNoMac = "The job was not acquired by Runner of type hosted even after multiple attempts"
    static let lost = "The self-hosted runner lost communication with the server. Verify the machine is running and has a healthy network connection."

    /// Runs the step of `retry.yml` with a pretended `gh`, and returns the `gh run rerun` that it calls. Each list is one attempt of the run.
    private static func startedAgain(_ attempts: [Job]...) async throws -> [String] {
        let folder = try ScratchFolder()
        defer { folder.remove() }
        try folder.write(#"""
        #!/bin/bash
        filter=.
        for ((i = 1; i <= $#; i++)); do
          if [[ "${!i}" == --jq ]]; then next=$((i + 1)); filter="${!next}"; fi
        done
        case "$*" in
          *attempts/*/jobs*) [[ "$*" =~ attempts/([0-9]+)/jobs ]]; jq -r "$filter" "$ANSWERS/jobs-${BASH_REMATCH[1]}.json" ;;
          *check-runs/*) [[ "$*" =~ check-runs/([0-9]+)/ ]]; jq -r "$filter" "$ANSWERS/notes-${BASH_REMATCH[1]}.json" ;;
          "run list"*) echo '[{"databaseId":77}]' | jq -r "$filter" ;;
          "run rerun"*) echo "AGAIN: $*" ;;
          *) echo "error: nobody expected gh $*" >&2; exit 1 ;;
        esac
        """#, to: "gh", isProgram: true)
        for (index, jobs) in attempts.enumerated() {
            try folder.write(#"[{"jobs":[\#(jobs.map(\.json).joined(separator: ","))]}]"#, to: "jobs-\(index + 1).json")
            for job in jobs {
                try folder.write("[\(job.note.map { #"{"message":"\#($0)"}"# } ?? "")]", to: "notes-\(job.id).json")
            }
        }
        try folder.write(commands(in: workflow("retry.yml"), after: "steps:"), to: "step.sh")
        let result = try await runProcess(
            "/bin/bash", "-e", folder.url.appending(path: "step.sh").path(percentEncoded: false), tools: folder.url,
            environment: [
                "ANSWERS": folder.url.path(percentEncoded: false), "GITHUB_REPOSITORY": "o/r", "RUN": "77",
                "ATTEMPT": "\(attempts.count)", "WORKFLOW": "5", "BRANCH": "main",
            ]
        )
        #expect(result.code == 0, "\(result.output)")
        return result.output.split(separator: "\n").filter { $0.hasPrefix("AGAIN: ") }.map { String($0.dropFirst(7)) }
    }

    @Test("A job in which a step has failed stays failed, also if its Mac was lost later")
    func failedStep() async throws {
        let failed = Job(id: 2, steps: ["success", "failure", nil], note: Self.lost)
        #expect(try await Self.startedAgain([Job(id: 1, name: "macOS", conclusion: "success", steps: ["success"]), failed]) == [])
        // Another job can still start again, and only that one.
        let waiting = Job(id: 3, name: "macOS 26", conclusion: "cancelled", note: Self.gotNoMac)
        #expect(try await Self.startedAgain([failed, waiting]) == ["run rerun --repo o/r --job 3"])
        // A job carried over without steps in a later attempt still stays failed if its earlier attempt had a failed step.
        let carriedOver = Job(id: 12, steps: [], note: nil)
        #expect(try await Self.startedAgain([failed], [carriedOver]) == [])
    }

    @Test("A job that got no Mac, or lost it before anything failed, starts again")
    func noMac() async throws {
        let waiting = Job(id: 1, name: "macOS", conclusion: "cancelled", note: Self.gotNoMac)
        let lost = Job(id: 2, steps: ["success", nil, nil], note: Self.lost)
        #expect(try await Self.startedAgain([waiting, lost]) == ["run rerun 77 --repo o/r --failed"])
        let stopped = Job(id: 3, name: "tvOS", conclusion: "cancelled", steps: ["success", "cancelled"], note: "The run was canceled by @somebody.")
        #expect(try await Self.startedAgain([stopped]) == [])
    }

    @Test("When GitHub no longer says why a job ended, an earlier attempt of the run does")
    func earlierAttempt() async throws {
        // GitHub starts one job at a time when another one has failed. The others get a new number, and lose their notes.
        let failed = Job(id: 1, name: "macOS", steps: ["failure"], completedAt: "2026-12-31T01:00:00Z")
        let lost = Job(id: 2, steps: ["success", nil], note: Self.lost)
        let waiting = Job(id: 3, name: "tvOS", conclusion: "cancelled", note: Self.gotNoMac)
        var failedLater = failed, lostLater = lost, waitingLater = waiting
        (failedLater.id, lostLater.id, waitingLater.id) = (11, 12, 13)
        (lostLater.note, waitingLater.note) = (nil, nil)
        #expect(try await Self.startedAgain([failed, waiting], [failedLater, waitingLater]) == ["run rerun --repo o/r --job 13"])
        #expect(try await Self.startedAgain([failed, lost], [failedLater, lostLater]) == ["run rerun --repo o/r --job 12"])
    }

    /// The non-comment lines of one job under `jobs:` in a workflow file.
    private static func job(_ name: String, in workflow: String) throws -> [String] {
        let lines = workflow.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let jobsIndex = try #require(lines.firstIndex(of: "jobs:"))
        let start = try #require(lines[jobsIndex...].firstIndex(of: "  \(name):"))
        var body: [String] = []
        for line in lines[(start + 1)...] {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if !line.isEmpty, !line.hasPrefix("   "), !trimmed.hasPrefix("#") {
                break
            }
            if !trimmed.hasPrefix("#") {
                body.append(line)
            }
        }
        return body
    }

    // MARK: The Mac of a job

    @Test("Each job on a Mac first says which versions it has")
    func versionsFirst() throws {
        let tests = try Self.workflow("tests.yml")
        let jobs = tests.components(separatedBy: "\n    steps:\n").dropFirst()
        #expect(jobs.count >= 4)
        for job in jobs {
            #expect(job.hasPrefix("      - &versions\n") || job.hasPrefix("      - *versions\n"), "\(job.prefix(80))")
        }
    }

    @Test("first-27 runs package tests on Xcode 27.0 and prints versions first")
    func first27Job() throws {
        let first27 = try Self.job("first-27", in: Self.workflow("tests.yml"))
        #expect(first27.contains("    runs-on: xcode-27"))
        #expect(first27.contains("      DEVELOPER_DIR: /Applications/Xcode_27.0.app/Contents/Developer"))
        let stepsIndex = try #require(first27.firstIndex(of: "    steps:"))
        #expect(stepsIndex + 1 < first27.count)
        #expect(first27[stepsIndex + 1] == "      - *versions")
        #expect(first27.contains { $0.contains("./scripts/test-package.sh build") })
        #expect(first27.contains { $0.contains("./scripts/test-package.sh run") })
        #expect(first27.contains("          path: .build/package-test-logs"))
    }

    @Test("simulators runs ipados@oldest and macos uploads package-test-logs-* artifacts")
    func simulatorsMatrixAndPackageLogUpload() throws {
        let tests = try Self.workflow("tests.yml")

        let simulators = try Self.job("simulators", in: tests)
        let hasIPadOSOldest = simulators.contains { line in
            let code = line.split(separator: "#", maxSplits: 1).first.map(String.init) ?? line
            return code.contains("tests:") && code.range(of: #"(?:^|[\s,])ipados@oldest(?:[\s,}]|$)"#, options: .regularExpression) != nil
        }
        #expect(hasIPadOSOldest)
        #expect(simulators.contains { $0.contains("./scripts/test-simulators.sh ${{ matrix.tests }}") })

        let macos = try Self.job("macos", in: tests)
        #expect(macos.contains { $0.trimmingCharacters(in: .whitespaces) == ".build/package-test-logs" })
        #expect(macos.contains { $0.trimmingCharacters(in: .whitespaces) == ".build/package-test-logs-*" })
    }

    @Test("The log of a Mac of our own names neither its home folder nor its account", arguments: ["self-hosted", "github-hosted"])
    func masks(kind: String) async throws {
        let folder = try ScratchFolder()
        defer { folder.remove() }
        try folder.write(Self.commands(in: Self.workflow("tests.yml"), after: "- &versions"), to: "step.sh")
        try folder.write("#!/bin/bash\necho somebody\n", to: "id", isProgram: true)
        try folder.write("#!/bin/bash\necho 'Xcode 27.0'\n", to: "xcodebuild", isProgram: true)
        let result = try await runProcess(
            "/bin/bash", "-e", folder.url.appending(path: "step.sh").path(percentEncoded: false), tools: folder.url,
            environment: ["RUNNER_ENVIRONMENT": kind, "HOME": "/Users/somebody", "DEVELOPER_DIR": folder.url.path(percentEncoded: false)]
        )
        #expect(result.code == 0)
        var lines = result.output.split(separator: "\n").map(String.init)
        if kind == "self-hosted" {
            #expect(lines.prefix(2) == ["::add-mask::/Users/somebody", "::add-mask::somebody"])
            lines.removeFirst(2)
        }
        // The account of GitHub's Macs has the name `runner`, and that word has to stay readable.
        #expect(!lines.contains { $0.contains("somebody") })
        #expect(lines.contains { $0.hasPrefix("ProductVersion:") })
        #expect(lines.last == "Xcode 27.0")
    }
}
#endif
