#if !os(watchOS)
#if os(macOS)
import AppKit
#endif
import Foundation
import SwiftUI
import Synchronization
import FyreBridge
import FyreCraneMock
import FyreSwiftUI

/// A page that hears of files, and reads them as its script would.
@MainActor
public final class FilePage {
    public struct File: Decodable, Equatable {
        public let id: String
        public let name: String
        public let type: String
        public let size: Int
    }

    public struct Event: Sendable {
        public let name: String
        public let json: String
        public let isFromUser: Bool

        public var files: [File] { value.files ?? [] }
        public var text: [String] { value.text ?? [] }
        public var fields: [String: Any] {
            (try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]) ?? [:]
        }

        private var value: Value {
            (try? JSONDecoder().decode(Value.self, from: Data(json.utf8))) ?? Value(files: nil, text: nil)
        }

        private struct Value: Decodable {
            let files: [File]?
            let text: [String]?
        }
    }

    public let engine: FyreEngine
    public let session: FyreTabSession
    public let window: HostedWindow<FyreView>
    public let script: CallingPage
    /// A folder whose name no page may learn. It is there until the test closes the page.
    public let folder = FileManager.default.temporaryDirectory.appending(path: "\(folderPrefix)\(UUID())")
    private static let folderPrefix = "secret-project-"
    public let host = LocalVMLMockHost()
    private let heard = Heard()
    #if !os(tvOS)
    /// SwiftUI reads some of what has been dropped only later.
    private var drags: [Drag] = []
    #endif

    private final class Heard: Sendable {
        let all = Mutex<[Event]>([])
        let requests = Mutex<[FyreRouteRequest]>([])
    }

    /// Shows an element. `registry` says what the app allows. A form in it can go to `/send`.
    public init(_ element: String = "<Text>Hello</Text>", registry: FyreElementRegistry = .standard()) async throws {
        Self.removeOldFolders()
        host.registerRoute("/", vml: element)
        host.registerDynamicRoute("/send") { [heard] request in
            heard.requests.withLock { $0.append(request) }
            return .vml("<Text>Thanks</Text>")
        }
        host.onInput { [heard] _, _, event in
            guard case .customEvent(_, let name, let json, let isFromUser) = event else { return }
            heard.all.withLock { $0.append(Event(name: name, json: json ?? "", isFromUser: isFromUser)) }
        }
        engine = FyreEngine(host: host, registry: registry)
        session = try await engine.openTab(url: URL(string: "https://app.example/"))
        window = HostedWindow(FyreView(session: session), size: CGSize(width: 320, height: 240))
        script = CallingPage(host: host, tabID: session.id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        _ = await waitUntil { window.hasAppeared && session.store.root != nil }
    }

    /// Goes on to a page with another element.
    public func show(_ element: String) async {
        host.registerRoute("/next", vml: element)
        let root = session.store.root
        session.navigate(to: URL(string: "https://app.example/next")!)
        _ = await waitUntil { session.store.root !== root }
    }

    /// Gives the first element another style, and turns its attribute `open` on. The page stays the same.
    public func open(_ style: String) {
        guard let element else { return }
        host.emitOps(tabID: session.id, ops: [.setResolvedStyles(nodeID: element.id, statements: [style])])
        set("open", to: "true")
    }

    /// Gives an attribute another value: of the element with this `id`, or else of the first one.
    public func set(_ name: String, to value: String, on id: String? = nil) {
        guard let element = id.map(node) ?? element else { return }
        host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: element.id, name: name, value: value)])
    }

    private var element: FyreNode? {
        var elements = [session.store.root].compactMap(\.self)
        while let element = elements.popLast() {
            if element.tagName == "Text" { return element }
            elements += element.children
        }
        return nil
    }

    /// The element with this `id`.
    public func node(_ id: String) -> FyreNode? {
        var elements = [session.store.root].compactMap(\.self)
        while let element = elements.popLast() {
            if element.explicitID == id { return element }
            elements += element.children
        }
        return nil
    }

    /// Presses the button with this `id`.
    public func press(_ id: String) {
        if let button = node(id) { session.activate(button.id) }
    }

    /// What the server has got from the forms of the page.
    public var requests: [FyreRouteRequest] { heard.requests.withLock { $0 } }

    #if os(macOS)
    /// Drops `items` on the element, and says whether it takes them.
    @discardableResult
    public func drop(_ items: [any NSPasteboardWriting]) async -> Bool {
        _ = await waitUntil { window.dropDestination != nil }
        guard let destination = window.dropDestination else { return false }
        window.layout()
        let drag = Drag(of: items, in: window.window)
        drags.append(drag)
        defer {
            if destination.responds(to: #selector(NSView.draggingEnded(_:))) { destination.draggingEnded(drag) }
        }
        guard !destination.draggingEntered(drag).isEmpty || !destination.draggingUpdated(drag).isEmpty else { return false }
        return destination.prepareForDragOperation(drag) && destination.performDragOperation(drag)
    }
    #elseif !os(tvOS)
    /// Drops `items` on the element, and says whether it takes them.
    @discardableResult
    public func drop(_ items: [NSItemProvider]) async -> Bool {
        _ = await waitUntil { window.dropDestination != nil }
        guard let destination = window.dropDestination, let delegate = destination.delegate else { return false }
        window.layout()
        let drag = Drag(of: items, in: window.window)
        drags.append(drag)
        delegate.dropInteraction?(destination, sessionDidEnter: drag)
        defer { delegate.dropInteraction?(destination, sessionDidEnd: drag) }
        // SwiftUI can have the interaction before it shows the element.
        let isTaken = await waitUntil { delegate.dropInteraction?(destination, sessionDidUpdate: drag).operation == .copy }
        if isTaken {
            delegate.dropInteraction?(destination, performDrop: drag)
            delegate.dropInteraction?(destination, concludeDrop: drag)
        }
        return isTaken
    }
    #endif

    public var events: [Event] { heard.all.withLock { $0 } }

    /// Waits for the first event with this name.
    public func event(_ name: String) async -> Event? {
        _ = await waitUntil { events.contains { $0.name == name } }
        return events.first { $0.name == name }
    }

    /// Creates a file of the user.
    public func file(_ name: String, _ content: String) throws -> URL {
        try file(name, Data(content.utf8))
    }

    public func file(_ name: String, _ content: Data) throws -> URL {
        let file = folder.appending(path: name)
        try content.write(to: file)
        return file
    }

    /// What the page gets when it reads a part of a file.
    public func read(_ id: String, offset: Int = 0, length: Int = 1_000) async -> FyreCallResponse? {
        await script.call("fyre.files", "read", #"{"id":"\#(id)","offset":\#(offset),"length":\#(length)}"#)
    }

    /// The text of a file, if the page can read it.
    public func text(of file: File) async -> String? {
        guard case .bytes(let data) = await read(file.id) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    /// A test that somebody stops leaves its folder. Others can run right now, so only old ones go.
    private static func removeOldFolders() {
        let folder = FileManager.default.temporaryDirectory
        for file in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])) ?? []
        where file.lastPathComponent.hasPrefix(folderPrefix) {
            guard let date = try? file.resourceValues(forKeys: [.creationDateKey]).creationDate else { continue }
            if date.timeIntervalSinceNow < -3_600 { try? FileManager.default.removeItem(at: file) }
        }
    }

    /// A test that fails may not get as far as `close`.
    deinit { try? FileManager.default.removeItem(at: folder) }

    public func close() async {
        window.close()
        await engine.shutdown()
        #if os(macOS)
        for drag in drags { drag.draggingPasteboard.releaseGlobally() }
        #endif
        try? FileManager.default.removeItem(at: folder)
    }
}
#endif
