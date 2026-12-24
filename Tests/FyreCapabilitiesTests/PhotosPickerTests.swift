#if os(macOS)
import PhotosUI
import SwiftUI
import Testing
import FyreBridge
@testable import FyreSwiftUI
import FyreTestSupport

/// The picker of the system never opens here, because it shows the photos of whoever runs the test.
@Suite("Photos that the user chooses", .oneAtATime)
@MainActor
struct PhotosPickerTests {
    nonisolated private static let basics = "isPresented: attr(open), selection: attr(photo)"

    // MARK: - Arguments

    @Test("A page can write every argument of SwiftUI")
    func arguments() throws {
        let simple = try PhotosPickerModifier(Self.basics)
        #expect(simple.isPresented.attributeName == "open" && simple.selection.attributeName == "photo")
        #expect(!simple.allowsSeveral && simple.maxSelectionCount == nil && simple.selectionBehavior == .default)
        #expect(simple.filter == nil && simple.preferredItemEncoding == .automatic)

        let full = try PhotosPickerModifier("""
        \(Self.basics), maxSelectionCount: 3, selectionBehavior: .ordered, matching: .images, preferredItemEncoding: .current
        """)
        #expect(full.allowsSeveral && full.maxSelectionCount == 3 && full.selectionBehavior == .ordered)
        #expect(full.filter == .images && full.preferredItemEncoding == .current)

        let unlimited = try PhotosPickerModifier("\(Self.basics), maxSelectionCount: nil, matching: nil")
        #expect(unlimited.allowsSeveral && unlimited.maxSelectionCount == nil && unlimited.filter == nil)
    }

    @Test("A page can write every value of SwiftUI")
    func values() throws {
        let filters: [(String, PHPickerFilter)] = [
            (".images", .images), (".videos", .videos), (".livePhotos", .livePhotos), (".depthEffectPhotos", .depthEffectPhotos),
            (".bursts", .bursts), (".panoramas", .panoramas), (".screenshots", .screenshots),
            (".screenRecordings", .screenRecordings), (".cinematicVideos", .cinematicVideos), (".slomoVideos", .slomoVideos),
            (".timelapseVideos", .timelapseVideos), (".spatialMedia", .spatialMedia),
            (".playbackStyle(.image)", .playbackStyle(.image)), (".playbackStyle(.imageAnimated)", .playbackStyle(.imageAnimated)),
            (".playbackStyle(.livePhoto)", .playbackStyle(.livePhoto)), (".playbackStyle(.video)", .playbackStyle(.video)),
            (".playbackStyle(.videoLooping)", .playbackStyle(.videoLooping)),
            (".any(of: [.images, .videos])", .any(of: [.images, .videos])), (".not(.images)", .not(.images)),
            (".all(of: [.images, .not(.screenshots)])", .all(of: [.images, .not(.screenshots)])),
        ]
        // Only one of them says the same as another one: `.livePhotos` and `.playbackStyle(.livePhoto)`.
        #expect(Set(filters.map(\.1)).count == filters.count - 1)
        for (text, filter) in filters {
            #expect(try PhotosPickerModifier("\(Self.basics), matching: \(text)").filter == filter, "\(text)")
        }
        let behaviors: [(String, PhotosPickerSelectionBehavior)] = [
            (".default", .default), (".ordered", .ordered), (".continuous", .continuous),
            (".continuousAndOrdered", .continuousAndOrdered),
        ]
        for (text, behavior) in behaviors {
            #expect(try PhotosPickerModifier("\(Self.basics), selectionBehavior: \(text)").selectionBehavior == behavior, "\(text)")
        }
        let encodings: [(String, PhotosPickerItem.EncodingDisambiguationPolicy)] = [
            (".automatic", .automatic), (".current", .current), (".compatible", .compatible),
        ]
        for (text, encoding) in encodings {
            #expect(
                try PhotosPickerModifier("\(Self.basics), preferredItemEncoding: \(text)").preferredItemEncoding == encoding,
                "\(text)"
            )
        }
    }

    @Test("A warning names the argument that is wrong", arguments: [
        ("selection: attr(photo)", "isPresented"), ("isPresented: true, selection: attr(photo)", "isPresented"),
        ("isPresented: attr(open)", "selection"), ("isPresented: attr(open), selection: chosen", "selection"),
        ("\(basics), maxSelectionCount: 0", "maxSelectionCount"), ("\(basics), maxSelectionCount: .three", "maxSelectionCount"),
        ("\(basics), selectionBehavior: .sorted", "selectionBehavior"), ("\(basics), matching: .photos", "matching"),
        ("\(basics), matching: .any(of: [.images, .photos])", "matching"), ("\(basics), matching: .not(of: .images)", "matching"),
        ("\(basics), matching: .playbackStyle(.fast)", "matching"),
        // PhotosUI ends the app for these.
        ("\(basics), matching: .any(of: [])", "matching"), ("\(basics), matching: .not(.all(of: []))", "matching"),
        ("\(basics), matching: .playbackStyle(.unsupported)", "matching"),
        ("\(basics), preferredItemEncoding: .heic", "preferredItemEncoding"),
        ("\(basics), selectionRange: 1...3", "selectionRange"), ("\(basics), photoLibrary: .shared()", "photoLibrary"),
    ])
    func wrongArguments(arguments: String, name: String) {
        let messages = ModifierParser.parseStatic("photosPicker(\(arguments))").issues.map(\.message)
        #expect(messages.count == 1 && messages[0].contains("'\(name)'"), "\(messages)")
    }

    // MARK: - Choosing

    @Test("A page gets the photo that the user chooses, and the user finds it selected the next time")
    func onePhoto() async throws {
        let page = try await PhotoPage(Self.basics)
        await page.choose("a.png")
        let event = try #require(await page.change(1))
        let file = try #require(event.files.first)
        #expect(event.files.map(\.name) == ["a.png"] && file.type == "image/png")
        #expect(event.fields["attribute"] as? String == "photo" && event.fields["value"] as? String == file.id)
        #expect(event.fields["success"] as? Bool == true && event.isFromUser)
        #expect(await page.files.text(of: file) == "Photo a.png")
        // Only the page can change its attribute.
        #expect(page.selected.isEmpty)
        page.files.set("photo", to: file.id)
        #expect(await waitUntil { page.selected == ["a.png"] })

        // The page has this one already, so it only hears of the next choice.
        await page.choose("a.png")
        await page.choose()
        let empty = try #require(await page.change(2))
        #expect(empty.fields["value"] is NSNull && empty.fields["success"] as? Bool == true && empty.files.isEmpty)
        #expect(page.changes.count == 2)
        await page.close()
    }

    @Test("A page gets a list if the user can choose several photos", arguments: [
        (basics, "[]"), ("\(basics), maxSelectionCount: 3", ""), ("\(basics), selectionBehavior: .ordered", ""),
    ])
    func severalPhotos(arguments: String, attribute: String) async throws {
        let page = try await PhotoPage(arguments)
        page.files.set("photo", to: attribute)
        await page.choose("b.png", "a.png")
        let event = try #require(await page.change(1))
        #expect(event.files.map(\.name) == ["b.png", "a.png"])
        let ids = event.files.map(\.id)
        #expect(event.fields["value"] as? [String] == ids)

        page.files.set("photo", to: #"["\#(ids[0])", "\#(ids[1])"]"#)
        #expect(await waitUntil { page.selected == ["b.png", "a.png"] })
        await page.choose("a.png", "c.png")
        let next = try #require(await page.change(2))
        #expect(next.files.map(\.name) == ["a.png", "c.png"])
        // A photo that stays keeps its ID, and is not loaded again.
        #expect(next.files.first?.id == ids[1])
        #expect(page.loaded.sorted() == ["a.png", "b.png", "c.png"])
        await page.choose()
        #expect(try #require(await page.change(3)).fields["value"] as? [String] == [])
        await page.close()
    }

    @Test("If a photo cannot be loaded, the page hears it and keeps the photos that it has")
    func missingPhoto() async throws {
        let page = try await PhotoPage("\(Self.basics), maxSelectionCount: 3")
        await page.choose("a.png")
        let id = try #require(await page.change(1)?.files.first?.id)
        page.files.set("photo", to: #"["\#(id)"]"#)
        #expect(await waitUntil { page.selected == ["a.png"] })

        await page.choose("a.png", "missing.png")
        let failure = try #require(await page.change(2))
        #expect(failure.fields["success"] as? Bool == false && failure.files.isEmpty)
        #expect(failure.fields["value"] as? [String] == [id])
        await page.choose("a.png", "b.png")
        #expect(try #require(await page.change(3)).files.map(\.name) == ["a.png", "b.png"])
        await page.close()
    }

    @Test("While photos still load, only the newest choice counts, no photo loads twice, and the next page hears of none")
    func lateChoice() async throws {
        let page = try await PhotoPage("\(Self.basics), selectionBehavior: .continuous")
        page.isLoadingSlowly = true
        let first = Task { await page.choose("a.png") }
        #expect(await waitUntil { page.loaded == ["a.png"] })
        // The modifier does this when the user chooses again.
        first.cancel()
        let second = Task { await page.choose("a.png", "b.png") }
        #expect(await waitUntil { page.loaded == ["a.png", "b.png"] })
        page.isLoadingSlowly = false
        await first.value
        await second.value
        #expect(try #require(await page.change(1)).files.map(\.name) == ["a.png", "b.png"])

        page.isLoadingSlowly = true
        let late = Task { await page.choose("c.png") }
        #expect(await waitUntil { page.loaded.last == "c.png" })
        await page.files.show("<Text>Next</Text>")
        page.isLoadingSlowly = false
        await late.value
        page.files.session.dispatchCustomEvent(try #require(page.files.session.store.root).id, name: "later", detailJSON: "{}")
        #expect(await page.files.event("later") != nil)
        #expect(page.changes.count == 1)
        await page.close()
    }

    @Test("When the tab closes, its photos go, and none loads any more")
    func closedTab() async throws {
        let page = try await PhotoPage("\(Self.basics), maxSelectionCount: 3")
        await page.choose("a.png")
        let id = try #require(await page.change(1)?.files.first?.id)
        let session = page.files.session
        let files = session.pageFiles
        page.isLoadingSlowly = true
        let late = Task { await files.add([PhotosPickerItem(itemIdentifier: "b.png")]) }
        #expect(await waitUntil { page.loaded.last == "b.png" })

        await session.engine.closeTab(session)
        #expect(await late.value == nil)
        #expect(page.cancelled == ["b.png"])
        #expect(files[id] == nil && files.photo(withID: id) == nil)
        await page.close()
    }
}

extension PhotosPickerModifier {
    fileprivate init(_ arguments: String) throws {
        let call = ModifierSyntaxParser.parseChains(from: "photosPicker(\(arguments))").calls.first
        try self.init(syntax: try #require(call))
    }
}

/// A page with a `photosPicker` on its element. The photos are files of the test, and the name of a photo is its identifier.
@MainActor
private final class PhotoPage {
    let files: FilePage
    private let element: FyreTransferElement
    private let modifier: PhotosPickerModifier
    /// SwiftUI hands over the same item again for a photo that stays selected. Two items with one identifier are not equal.
    private var photos: [String: PhotosPickerItem] = [:]
    /// Every photo that the page has tried to load.
    private(set) var loaded: [String] = []
    private(set) var cancelled: [String] = []
    var isLoadingSlowly = false

    init(_ arguments: String) async throws {
        files = try await FilePage()
        modifier = try PhotosPickerModifier(arguments)
        let node = try #require(files.session.store.root?.children.first { $0.tagName == "Text" } ?? files.session.store.root)
        element = FyreTransferElement(node: node, session: files.session)
        for name in ["a.png", "b.png", "c.png"] { _ = try files.file(name, "Photo \(name)") }
        files.session.pageFiles.loadPhoto = { [weak self, folder = files.folder] photo in
            let name = try #require(photo.itemIdentifier)
            await self?.wait(for: name)
            return .file(try FyreUserFile(copyOf: folder.appending(path: name)))
        }
    }

    private func wait(for name: String) async {
        loaded.append(name)
        _ = await waitUntil { !self.isLoadingSlowly }
        if Task.isCancelled { cancelled.append(name) }
    }

    /// Does what the modifier does when the user has chosen photos.
    func choose(_ names: String...) async {
        for name in names where photos[name] == nil { photos[name] = PhotosPickerItem(itemIdentifier: name) }
        await element.choose(names.compactMap { photos[$0] }, with: modifier)
    }

    /// The photos that are selected when the picker opens.
    var selected: [String] {
        element.selection(of: modifier).ids.compactMap { element.files.photo(withID: $0)?.itemIdentifier }
    }

    var changes: [FilePage.Event] { files.events.filter { $0.name == "change" } }

    /// The event with this number, counted from 1.
    func change(_ number: Int) async -> FilePage.Event? {
        _ = await waitUntil { changes.count >= number }
        return changes.count >= number ? changes[number - 1] : nil
    }

    func close() async {
        await files.close()
    }
}
#endif
