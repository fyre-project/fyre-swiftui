import Foundation
import Synchronization
import Testing
@testable import FyreSwiftUI
import FyreTestSupport

@Suite("Where files from servers are", .oneAtATime)
struct FileFolderTests {
    private struct Refusal: Error {}

    private static func withRoot(_ test: (URL) async throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "fyre-files-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        try await test(root)
    }

    private static func exists(_ file: URL) -> Bool { FileManager.default.fileExists(atPath: file.path) }

    @Test("Two files with the same name do not meet, and each goes with its folder")
    func separateFiles() async throws {
        try await Self.withRoot { root in
            let folder = FyreFileFolder(root: root)
            let first = try #require(await folder.place(for: "a.pdf"))
            let second = try #require(await folder.place(for: "a.pdf"))
            #expect(first != second)
            #expect([first, second].map(\.lastPathComponent) == ["a.pdf", "a.pdf"])
            // The engine makes the file itself.
            #expect(!Self.exists(first))
            for place in [first, second] { try Data("a".utf8).write(to: place) }

            await folder.remove(first)
            #expect(!Self.exists(first.deletingLastPathComponent()))
            #expect(Self.exists(second))
        }
    }

    @Test("At the start, the files that an ended process has left go")
    func leftovers() async throws {
        try await Self.withRoot { root in
            // Nobody holds this lock any more.
            let left = root.appending(path: "left/1/a.pdf")
            try FileManager.default.createDirectory(at: left.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("a".utf8).write(to: left)
            try Data().write(to: root.appending(path: "left.lock"))

            let folder = FyreFileFolder(root: root)
            let names = try FileManager.default.contentsOfDirectory(atPath: root.path)
            #expect(!names.contains { $0.hasPrefix("left") })
            withExtendedLifetime(folder) {}
        }
    }

    #if os(macOS)
    @Test("The files of another process that still runs stay")
    func otherProcess() async throws {
        try await Self.withRoot { root in
            // The system asks who holds a lock, and not which process that is in. So another object is as good.
            let running = FyreFileFolder(root: root)
            let place = try #require(await running.place(for: "a.pdf"))
            try Data("a".utf8).write(to: place)
            let next = FyreFileFolder(root: root)
            #expect(Self.exists(place))
            withExtendedLifetime((running, next)) {}
        }
    }
    #endif

    #if os(macOS)
    @Test("A saved file is a copy with the same mark, also in the place of an old file")
    func saved() async throws {
        func setMark(_ mark: String, on file: URL) { _ = mark.withCString { setxattr(file.path, "dev.fyre.test", $0, strlen($0), 0, 0) } }
        func hasMark(_ mark: String, _ file: URL) -> Bool {
            var bytes = [UInt8](repeating: 0, count: 100)
            let length = getxattr(file.path, "dev.fyre.test", &bytes, bytes.count, 0, 0)
            return length >= 0 && String(decoding: bytes.prefix(length), as: UTF8.self) == mark
        }
        try await Self.withRoot { root in
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let file = root.appending(path: "invoice.pdf")
            let place = root.appending(path: "saved.pdf")
            for content in ["first", "second"] {
                try Data(content.utf8).write(to: file)
                setMark(content, on: file)
                try await FyreSaveDialog.Opener.save(file, at: place)
                #expect(try String(contentsOf: place, encoding: .utf8) == content)
                #expect(hasMark(content, place))
            }
            // Until the client no longer needs it, the user can save the file again.
            #expect(Self.exists(file))
        }
    }
    #endif

    @Test("What a page saves gets the mark with its address, and is not there without it")
    func written() async throws {
        defer { FyreFileMark.action.withLock { $0 = { _, _ in } } }
        try await Self.withRoot { root in
            let marked = Mutex<[[URL]]>([])
            FyreFileMark.action.withLock { $0 = { file, address in marked.withLock { $0.append([file, address]) } } }
            let folder = FyreFileFolder(root: root)
            let page = URL(string: "https://app.example/orders")!
            let file = try #require(await folder.write(Data("a,b".utf8), as: "a.csv", from: page))
            #expect(try String(contentsOf: file, encoding: .utf8) == "a,b" && file.lastPathComponent == "a.csv")
            #expect(marked.withLock { $0 } == [[file, page]])
            await folder.remove(file)

            FyreFileMark.action.withLock { $0 = { _, _ in throw Refusal() } }
            #expect(await folder.write(Data("a,b".utf8), as: "a.csv", from: page) == nil)
            let files = FileManager.default.enumerator(atPath: root.path)?.allObjects as? [String]
            #expect(files?.contains { $0.hasSuffix("a.csv") } == false)
        }
    }
}
