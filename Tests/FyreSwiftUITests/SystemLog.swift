#if os(macOS)
import Foundation
import OSLog
import Testing
import FyreTestSupport

/// What Fyre has logged since this was created, as anyone who gets the log can read it.
@MainActor
struct SystemLog {
    private let start: String

    init() {
        let start = "Start of test \(UUID())"
        self.start = start
        Logger(subsystem: "dev.fyre.tests", category: "tests").notice("\(start, privacy: .public)")
    }

    /// The entries, once all of `expected` is in them.
    /// Debug messages are only there if the tests run with `OS_ACTIVITY_MODE=debug`.
    func entries(with expected: String...) async throws -> [OSLogEntryLog] {
        var log: Result<[OSLogEntryLog], any Error> = .success([])
        // Reading the log takes a second or more.
        let isComplete = await waitUntil(minimumChecks: 3) {
            log = Result { try read() }
            let messages = (try? log.get())?.map(\.composedMessage) ?? []
            return expected.allSatisfy { text in messages.contains { $0.contains(text) } }
        }
        let entries = try log.get()
        #expect(isComplete, "\(entries.map(\.composedMessage))")
        return entries
    }

    private func read() throws -> [OSLogEntryLog] {
        let store = try OSLogStore(scope: .currentProcessIdentifier)
        let isFromFyre = NSPredicate(format: "subsystem CONTAINS[c] 'fyre'")
        let entries = try store.getEntries(matching: isFromFyre).compactMap { $0 as? OSLogEntryLog }
        // The clock of the log is a little behind, so a date would not tell which test an entry is from.
        guard let start = entries.lastIndex(where: { $0.composedMessage == start }) else { return [] }
        // The store has given every entry twice once. Two messages never have the same time.
        var known: Set<String> = []
        return entries[(start + 1)...].filter { known.insert("\($0.date.timeIntervalSince1970) \($0.composedMessage)").inserted }
    }
}
#endif
