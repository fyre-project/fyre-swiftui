import Foundation
import os
import Synchronization
#if os(macOS)
import CoreServices
#endif

/// Where the files from servers are, until the user has saved or closed them.
///
/// On a Mac, several processes of the app can run at the same time, and one can end without a word. So each has a folder of its
/// own and a lock, which the system takes away with the process.
final class FyreFileFolder: Sendable {
    /// The one of this process. The first access removes what ended processes have left.
    static let shared = FyreFileFolder(
        // All Mac apps without a sandbox share `Library/Caches`.
        root: URL.cachesDirectory
            .appending(path: Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName)
            .appending(path: "dev.fyre.crane.files")
    )

    private let root: URL
    private let name = UUID().uuidString

    #if os(macOS)
    private let lock: Int32
    #endif

    init(root: URL) {
        self.root = root
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        #if os(macOS)
        // The lock is there before the folder, so nobody ever finds a folder in use without one.
        lock = Self.takeLock(of: name, in: root)
        #endif
        removeLeftovers()
    }

    deinit {
        removeFolder(name)
        #if os(macOS)
        close(lock)
        #endif
    }

    /// Where a new file can go, in a folder for this file alone. `nil` if the disk has no room for that.
    func place(for fileName: String) async -> URL? {
        let folder = root.appending(path: name).appending(path: UUID().uuidString)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return folder.appending(path: fileName, directoryHint: .notDirectory)
        } catch {
            FyreLoggers.engine.warning("Cannot make a folder for a file: \(error.localizedDescription, privacy: .private)")
            return nil
        }
    }

    /// Writes what a page wants to save. `nil` if that does not work.
    func write(_ data: Data, as fileName: String, from page: URL) async -> URL? {
        guard let file = await place(for: fileName) else { return nil }
        do {
            try data.write(to: file)
        } catch {
            FyreLoggers.engine.warning("Cannot write a file: \(error.localizedDescription, privacy: .private)")
            await remove(file)
            return nil
        }
        if await FyreFileMark.set(on: file, from: page) { return file }
        await remove(file)
        return nil
    }

    /// Removes a file with its folder. The user can already have moved it elsewhere.
    func remove(_ file: URL) async {
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
    }

    // MARK: - Files of Ended Processes

    private func removeLeftovers() {
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        for other in Set(entries.map { ($0 as NSString).deletingPathExtension }) where other != name {
            #if os(macOS)
            let lock = Self.takeLock(of: other, in: root)
            guard lock >= 0 else { continue }
            defer { close(lock) }
            #endif
            removeFolder(other)
        }
    }

    private func removeFolder(_ name: String) {
        for entry in [name, "\(name).lock"] { try? FileManager.default.removeItem(at: root.appending(path: entry)) }
    }

    #if os(macOS)
    /// Returns a negative number if a running process has the lock.
    private static func takeLock(of name: String, in root: URL) -> Int32 {
        open(root.appending(path: "\(name).lock").path, O_CREAT | O_RDWR | O_EXLOCK | O_NONBLOCK | O_CLOEXEC, 0o600)
    }
    #endif
}

/// The mark for files from the internet. With it, a Mac asks the user before it opens a program.
///
/// macOS keeps a list of all these files for the user. So the tests put something else in the place of ``action``.
package enum FyreFileMark {
    package typealias Action = @Sendable (_ file: URL, _ address: URL) throws -> Void

    package static let action = Mutex<Action>(system)

    /// Returns `false` if the file cannot have the mark. Then nobody may get it.
    static func set(on file: URL, from address: URL) async -> Bool {
        do {
            try action.withLock { $0 }(file, address)
            return true
        } catch {
            FyreLoggers.engine.warning("Cannot mark a file: \(error.localizedDescription, privacy: .private)")
            return false
        }
    }

    #if os(macOS)
    /// The attributes of a file with the mark. A file that somebody writes with them has it from the start.
    static func attributes(from address: URL) throws -> [String: Any] {
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try Data().write(to: file)
        try action.withLock { $0 }(file, address)
        return try FileWrapper(url: file).fileAttributes
    }
    #endif

    private static let system: Action = { file, address in
        #if os(macOS)
        let values = [
            kLSQuarantineTypeKey as String: kLSQuarantineTypeWebDownload as Any,
            // The rest of the address can hold a token, and every program of the user can read that list.
            kLSQuarantineDataURLKey as String: URL(string: address.schemeAndHost) ?? address,
        ]
        do {
            try (file as NSURL).setResourceValue(values, forKey: .quarantinePropertiesKey)
        } catch {
            // In a sandbox, the system itself marks what an app writes.
            guard try file.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties != nil else { throw error }
        }
        #endif
    }
}
