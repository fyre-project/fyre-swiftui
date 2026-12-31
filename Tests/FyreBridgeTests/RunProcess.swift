#if os(macOS)
import Foundation

/// Runs a program, and returns its exit code and all that it has written. Programs in the folder `tools` come before those of the system.
func runProcess(
    _ executable: String,
    _ arguments: String...,
    tools: URL? = nil,
    environment changes: [String: String] = [:]
) async throws -> (code: Int32, output: String) {
    let output = Pipe(), process = Process()
    process.executableURL = URL(filePath: executable)
    process.arguments = arguments
    // These tests can run in `scripts/limit.sh`, and on a Mac without the Xcode that the job names.
    var environment = ProcessInfo.processInfo.environment.filter { !["FYRE_STOPS_AT", "DEVELOPER_DIR"].contains($0.key) }
    let path = environment["PATH"] ?? "/usr/bin:/bin"
    if let tools { environment["PATH"] = "\(tools.path(percentEncoded: false)):\(path)" }
    process.environment = environment.merging(changes) { $1 }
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

/// A folder for one test, with pretended programs in it.
struct ScratchFolder {
    let url = FileManager.default.temporaryDirectory.appending(path: "fyre-scripts-\(UUID().uuidString)")

    init() throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    func write(_ text: String, to name: String, isProgram: Bool = false) throws {
        let file = url.appending(path: name)
        try Data(text.utf8).write(to: file)
        if isProgram {
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path(percentEncoded: false))
        }
    }

    func remove() {
        try? FileManager.default.removeItem(at: url)
    }
}
#endif
