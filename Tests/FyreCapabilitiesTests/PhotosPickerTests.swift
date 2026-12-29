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
        #expect(simple.isPresented.attributeName == "open" && simple.arguments.selection.attributeName == "photo")
        let plain = simple.arguments
        #expect(!plain.allowsSeveral && plain.maxSelectionCount == nil && plain.selectionBehavior == .default)
        #expect(plain.filter == nil && plain.preferredItemEncoding == .automatic)

        let full = try PhotosPickerModifier("""
        \(Self.basics), maxSelectionCount: 3, selectionBehavior: .ordered, matching: .images, preferredItemEncoding: .current
        """)
        let chosen = full.arguments
        #expect(chosen.allowsSeveral && chosen.maxSelectionCount == 3 && chosen.selectionBehavior == .ordered)
        #expect(chosen.filter == .images && chosen.preferredItemEncoding == .current)

        let unlimited = try PhotosPickerModifier("\(Self.basics), maxSelectionCount: nil, matching: nil")
        let free = unlimited.arguments
        #expect(free.allowsSeveral && free.maxSelectionCount == nil && free.filter == nil)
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
            #expect(try PhotosPickerModifier("\(Self.basics), matching: \(text)").arguments.filter == filter, "\(text)")
        }
        let behaviors: [(String, PhotosPickerSelectionBehavior)] = [
            (".default", .default), (".ordered", .ordered), (".continuous", .continuous),
            (".continuousAndOrdered", .continuousAndOrdered),
        ]
        for (text, behavior) in behaviors {
            #expect(try PhotosPickerModifier("\(Self.basics), selectionBehavior: \(text)").arguments.selectionBehavior == behavior, "\(text)")
        }
        let encodings: [(String, PhotosPickerItem.EncodingDisambiguationPolicy)] = [
            (".automatic", .automatic), (".current", .current), (".compatible", .compatible),
        ]
        for (text, encoding) in encodings {
            #expect(
                try PhotosPickerModifier("\(Self.basics), preferredItemEncoding: \(text)").arguments.preferredItemEncoding == encoding,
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
        ("\(basics), selectionRange: 3...1", "selectionRange"), ("\(basics), selectionRange: ...0", "selectionRange"),
        ("\(basics), selectionRange: 0..<1", "selectionRange"), ("\(basics), selectionRange: 2", "selectionRange"),
        // SwiftUI takes a number or a range, never both.
        ("\(basics), maxSelectionCount: 2, selectionRange: 1...3", "selectionRange"),
        ("\(basics), photoLibrary: .shared()", "photoLibrary"),
    ])
    func wrongArguments(arguments: String, name: String) {
        let messages = ModifierParser.parseStatic("photosPicker(\(arguments))").issues.map(\.message)
        #expect(messages.count == 1 && messages[0].contains("'\(name)'"), "\(messages)")
    }

    #if compiler(>=6.4.4)
    @available(macOS 27.3, *)
    @Test("A page can write each range of SwiftUI for `selectionRange`", arguments: [
        "1...3", "0...3", "2..<4", "...3", "..<3", "2...",
    ])
    func selectionRanges(range: String) {
        let issues = ModifierParser.parseStatic("photosPicker(\(Self.basics), selectionRange: \(range))").issues
        #expect(issues.isEmpty, "\(issues.map(\.message))")
    }
    #endif

    // MARK: - The Other Modifiers

    private func parse<Modifier: RuntimeViewModifier>(_ type: Modifier.Type, _ arguments: String) throws -> Modifier {
        let call = ModifierSyntaxParser.parseChains(from: "\(Modifier.baseName)(\(arguments))").calls.first
        return try Modifier(syntax: try #require(call))
    }

    @Test("A page can write every value of the modifiers that change the picker")
    func otherValues() throws {
        for (text, style) in [(".presentation", .presentation), (".inline", .inline), (".compact", .compact)] as [(String, PhotosPickerStyle)] {
            #expect(try parse(PhotosPickerStyleModifier.self, text).style == style, "\(text)")
        }
        let visibility = try parse(PhotosPickerAccessoryVisibilityModifier.self, ".hidden")
        #expect(visibility.visibility == .hidden && visibility.edges == .all)
        #expect(try parse(PhotosPickerAccessoryVisibilityModifier.self, ".visible, edges: [.top, .bottom]").edges == [.top, .bottom])

        let capabilities: [(String, PHPickerCapabilities)] = [
            (".search", .search), (".stagingArea", .stagingArea), (".collectionNavigation", .collectionNavigation),
            (".selectionActions", .selectionActions), (".sensitivityAnalysisIntervention", .sensitivityAnalysisIntervention),
            ("[.search, .stagingArea]", [.search, .stagingArea]), ("[]", []),
        ]
        for (text, value) in capabilities {
            #expect(try parse(PhotosPickerDisabledCapabilitiesModifier.self, text).capabilities == value, "\(text)")
        }

        guard #available(macOS 27.0, *) else { return }
        let removeKeywords = PHPickerMetadataOptions(rawValue: 1 << 3)
        #if compiler(>=6.4.4)
        #expect(removeKeywords == .removeKeywords)
        #endif
        let options: [(String, PHPickerMetadataOptions)] = [
            (".removeLocation", .removeLocation), (".removeCaptions", .removeCaptions), (".removeKeywords", removeKeywords),
            ("[.removeLocation, .removeKeywords]", [.removeLocation, removeKeywords]),
        ]
        for (text, value) in options {
            #expect(try parse(PhotosPickerMetadataOptionsModifier.self, text).options == value, "\(text)")
        }
        #expect(try parse(PhotosPickerSearchTextModifier.self, #""Flowers""#).text == "Flowers")
        #expect(try parse(PhotosPickerSearchTextModifier.self, "nil").text == nil)
    }

    #if compiler(>=6.4.4)
    @available(macOS 27.3, *)
    @Test("A page can write every value of the modifiers that came with 27.3")
    func newestValues() throws {
        for (text, value) in [
            (".automaticInteractiveDismissal", .automaticInteractiveDismissal), (".sidebar", .sidebar),
            (".automaticPreferredContentSize", .automaticPreferredContentSize),
        ] as [(String, PHPickerCapabilities)] {
            #expect(try parse(PhotosPickerDisabledCapabilitiesModifier.self, text).capabilities == value, "\(text)")
        }
        #expect(try parse(PhotosPickerMetadataOptionsModifier.self, ".removeAppleReferenceImage").options == .removeAppleReferenceImage)

        #expect(try parse(PhotosPickerAspectRatioModifier.self, ".device").aspectRatio == .device)
        #expect(try parse(PhotosPickerAspectRatioModifier.self, "PHPickerAspectRatio(1.5)").aspectRatio == PHPickerAspectRatio(1.5))
        #expect(try parse(PhotosPickerAspectRatioModifier.self, "nil").aspectRatio == nil)
        #expect(try parse(PhotosPickerAutomaticDismissDisabledModifier.self, "").isDisabled)
        #expect(try !parse(PhotosPickerAutomaticDismissDisabledModifier.self, "false").isDisabled)
        #expect(try parse(PhotosPickerTitleModifier.self, #""Profile Photo""#).text == "Profile Photo")
        #expect(try parse(PhotosPickerPromptModifier.self, #""Choose one""#).text == "Choose one")
        #expect(try parse(PhotosPickerContainerIdentifierModifier.self, #""A-1/L0/001""#).text == "A-1/L0/001")

        let primary: [(String, PHPickerPrimaryButtonType)] = [
            ("automatic", .automatic), ("hidden", .hidden), ("add", .add), ("done", .done), ("edit", .edit), ("save", .save),
            ("next", .next), ("choose", .choose), ("continue", .continue),
        ]
        let secondary: [(String, PHPickerSecondaryButtonType)] = [
            ("automatic", .automatic), ("hidden", .hidden), ("cancel", .cancel), ("back", .back), ("close", .close),
            ("clear", .clear),
        ]
        for (text, value) in primary {
            #expect(try parse(PhotosPickerButtonTypeModifier.self, "primary: .\(text), secondary: .back").primary == value, "\(text)")
        }
        for (text, value) in secondary {
            #expect(try parse(PhotosPickerButtonTypeModifier.self, "primary: .done, secondary: .\(text)").secondary == value, "\(text)")
        }
    }

    @available(macOS 27.3, *)
    @Test("A warning names the argument that is wrong, also in a modifier that came with 27.3", arguments: [
        ("photosPickerAspectRatio()", "aspectRatio"), ("photosPickerAspectRatio(1.5)", "aspectRatio"),
        ("photosPickerAspectRatio(PHPickerAspectRatio(0))", "aspectRatio"),
        ("photosPickerAutomaticDismissDisabled(.always)", "isDisabled"),
        ("photosPickerButtonType(primary: .done)", "secondary"), ("photosPickerButtonType(primary: .cancel, secondary: .back)", "primary"),
        ("photosPickerContainerIdentifier()", "containerIdentifier"), ("photosPickerPrompt()", "prompt"), ("photosPickerTitle()", "title"),
        ("photosPickerOnPrimaryAction()", "action"), ("photosPickerOnSecondaryAction()", "action"),
    ])
    func wrongNewestArguments(style: String, name: String) {
        let messages = ModifierParser.parseStatic(style).issues.map(\.message)
        #expect(messages.count == 1 && messages[0].contains("'\(name)'"), "\(messages)")
    }
    #endif

    @Test("A warning names the argument that is wrong in a modifier that changes the picker", arguments: [
        ("photosPickerStyle()", "style"), ("photosPickerStyle(.grid)", "style"),
        ("photosPickerAccessoryVisibility(edges: .top)", "visibility"),
        ("photosPickerAccessoryVisibility(.hidden, edges: .middle)", "edges"),
        ("photosPickerDisabledCapabilities()", "disabledCapabilities"),
        ("photosPickerDisabledCapabilities([.search, .zoom])", "disabledCapabilities"),
    ])
    func wrongOtherArguments(style: String, name: String) {
        let messages = ModifierParser.parseStatic(style).issues.map(\.message)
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

    /// The picker can cover the whole page, and an iPhone can be turned while it is open.
    @Test("A photo still loads when the page appears again behind the picker")
    func appearsAgain() async throws {
        let page = try await PhotoPage(Self.basics)
        page.isLoadingSlowly = true
        page.isOpen = true
        let choice = Task { await page.choose("a.png") }
        #expect(await waitUntil { page.loaded == ["a.png"] })
        page.isOpen = true
        page.isLoadingSlowly = false
        await choice.value
        #expect(await page.change(1)?.files.map(\.name) == ["a.png"])
        await page.close()
    }

    @Test("With `.continuous`, a page that has not answered yet hears each choice once")
    func continuousChoice() async throws {
        let page = try await PhotoPage("\(Self.basics), selectionBehavior: .continuous")
        page.isOpen = true
        await page.choose("a.png")
        await page.choose("a.png", "b.png")
        // When the picker closes, SwiftUI writes the photos again, and then those that the page still has.
        await page.choose("a.png", "b.png")
        page.isOpen = false
        await page.choose()
        // The page has not taken them, so it hears of them again the next time.
        page.isOpen = true
        await page.choose("a.png", "b.png")
        page.files.session.dispatchCustomEvent(try #require(page.files.session.store.root).id, name: "later", detailJSON: "{}")
        #expect(await page.files.event("later") != nil)
        #expect(page.changes.map { $0.files.map(\.name) } == [["a.png"], ["a.png", "b.png"], ["a.png", "b.png"]])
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
    private let choice = PhotoChoice()
    var isOpen = true {
        didSet { choice.start(with: isOpen ? photosOfPage : nil) }
    }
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
            return try FyreUserFile(copyOf: folder.appending(path: name))
        }
    }

    private func wait(for name: String) async {
        loaded.append(name)
        _ = await waitUntil { !self.isLoadingSlowly }
        if Task.isCancelled { cancelled.append(name) }
    }

    /// The user chooses photos. Returns when the page has heard of them.
    func choose(_ names: String...) async {
        for name in names where photos[name] == nil { photos[name] = PhotosPickerItem(itemIdentifier: name) }
        let binding = choice.binding(
            for: element, arguments: modifier.arguments, photosOfPage: photosOfPage, isOpen: .constant(isOpen)
        )
        binding.wrappedValue = names.compactMap { photos[$0] }
        await choice.loading?.value
    }

    private var photosOfPage: [PhotosPickerItem] { element.photos(in: element.selection(of: modifier.arguments)) }

    /// The photos that are selected when the picker opens.
    var selected: [String] { photosOfPage.compactMap(\.itemIdentifier) }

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
