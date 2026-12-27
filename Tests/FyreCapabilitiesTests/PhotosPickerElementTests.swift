#if os(macOS)
import PhotosUI
import SwiftUI
import Testing
import FyreBridge
@testable import FyreSwiftUI
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// The picker of the system opens here, but empty, and never with the photos of whoever runs the test.
@MainActor
@Suite("<PhotosPicker>", .oneAtATime)
struct PhotosPickerElementTests {
    @Test("Its button opens the picker, and the page hears which photos the user has chosen")
    func choose() async throws {
        let page = try await PickerPage("""
        <PhotosPicker id="photo" selection="[]" maxSelectionCount="3" matching="images" selectionBehavior="ordered" preferredItemEncoding="current">Choose</PhotosPicker>
        """)
        try await page.open()
        let configuration = try #require(page.configuration)
        #expect(configuration.selectionLimit == 3 && configuration.filter == .images)
        #expect(configuration.selection == .ordered && configuration.preferredAssetRepresentationMode == .current)

        try await page.choose(["b.png", "a.png"])
        let event = try #require(page.events.last)
        #expect(event.name == "change" && event.files.map(\.name) == ["b.png", "a.png"] && event.isFromUser)
        let ids = event.files.map(\.id)
        #expect(event.fields["attribute"] as? String == "selection" && event.fields["value"] as? [String] == ids)

        // As with the modifier, only the page changes its attribute. Then the picker shows the photos as chosen.
        let chosen = #"["\#(ids[0])", "\#(ids[1])"]"#
        page.files.set("selection", to: chosen, on: "photo")
        #expect(await waitUntil { page.files.node("photo")?.attributeValue(for: "selection") == chosen })
        try await page.open()
        #expect(page.configuration?.preselectedAssetIdentifiers == ["b.png", "a.png"])
        await page.close()
    }

    @Test("Without attributes, the user chooses one photo, and \"Cancel\" tells the page nothing")
    func onePhoto() async throws {
        let page = try await PickerPage("<PhotosPicker>Choose</PhotosPicker>")
        try await page.open()
        #expect(page.configuration?.selectionLimit == 1)
        try page.files.window.choose([])
        #expect(await waitUntil { page.picker == nil })
        #expect(page.events.isEmpty)

        try await page.open()
        try await page.choose(["a.png"])
        let event = try #require(page.events.last)
        #expect(event.name == "change" && page.events.filter { $0.name == "change" }.count == 1)
        #expect(event.fields["value"] as? String == event.files.first?.id && event.files.map(\.name) == ["a.png"])
        await page.close()
    }

    #if compiler(>=6.4.4)
    @available(macOS 27.3, *)
    @Test("`selectionRange` says how many photos the user chooses, on the button and on the modifier", arguments: [
        #"<PhotosPicker selectionRange:min="2" selectionRange:max="3">Choose</PhotosPicker>"#,
        #"<Button id="choose" open="false" style="photosPicker(isPresented: attr(open), selection: attr(photo), selectionRange: 2..&lt;4)">Choose</Button>"#,
    ])
    func selectionRange(element: String) async throws {
        let page = try await PickerPage(element)
        if element.hasPrefix("<Button") {
            page.files.set("open", to: "true", on: "choose")
            #expect(await waitUntil { page.picker != nil })
        } else {
            try await page.open()
        }
        let configuration = try #require(page.configuration)
        #expect(configuration.selectionLimit == 3 && configuration.minimumSelectionLimit == 2)
        await page.close()
    }
    #endif

    @Test("With `photosPickerStyle(.inline)`, the picker stands in the page")
    func inline() async throws {
        let page = try await PickerPage(#"<PhotosPicker style="photosPickerStyle(.inline).frame(width: 300, height: 200)">Choose</PhotosPicker>"#)
        #expect(await waitUntil { page.inlinePicker != nil })
        let photo = try page.photo("a.png")
        let picker = try #require(page.inlinePicker)
        try page.files.window.choose([photo.provider], in: picker)
        #expect(await waitUntil { photo.isLoading })
        photo.arrive()
        #expect(await page.files.event("change") != nil)
        await page.close()
    }

    @Test("It looks like the button of SwiftUI, and VoiceOver reads it so", arguments: [
        ("", false), (#"disabled="true""#, true),
    ])
    func looksLikeSwiftUI(attributes: String, isDisabled: Bool) async throws {
        let stock = PhotosPicker(selection: .constant(nil)) { Text("Choose") }
            .buttonStyle(.borderedProminent)
            .disabled(isDisabled)
        let vml = #"<PhotosPicker \#(attributes) style="buttonStyle(.borderedProminent)">Choose</PhotosPicker>"#
        try await expectMatch(vml, size: CGSize(width: 200, height: 80)) { stock }

        func buttons(_ elements: [AccessibilityElement]) -> [String] {
            elements.flatMap(\.all).filter { $0.role.hasPrefix("AXButton") }.map { "\($0.role) \($0.label ?? "") \($0.isEnabled)" }
        }
        let window = HostedWindow(stock, size: CGSize(width: 200, height: 80))
        #expect(await waitUntil { !buttons(window.accessibilityElements).isEmpty })
        let expected = buttons(window.accessibilityElements)
        window.close()
        let page = try await PickerPage(vml)
        #expect(await waitUntil { buttons(page.files.window.accessibilityElements) == expected }, "\(expected)")
        await page.close()
    }

    @Test("Without `fyre.filePicker`, the button opens nothing, and the page hears why")
    func withoutFilePicker() async throws {
        var codes: [String] = []
        let observer = FyreDiagnostics.addObserver { codes.append($0.code) }
        defer { FyreDiagnostics.removeObserver(observer) }
        let registry = FyreElementRegistry.standard()
        registry.unregisterCapability(id: FyreCapabilityID.filePicker)
        let page = try await PickerPage("<PhotosPicker>Choose</PhotosPicker>", registry: registry)
        #expect(await waitUntil { codes == ["FYRE-CALL-001"] })
        #expect(try #require(await page.button()).press())
        #expect(await waitUntilStill { page.picker == nil } == true)
        await page.close()
    }

    @Test("Each attribute that is wrong is reported, and the picker opens without it")
    func wrongAttributes() async throws {
        let page = try await PickerPage("""
        <PhotosPicker maxSelectionCount="0" selectionBehavior="sorted" matching="photos" preferredItemEncoding="heic">Choose</PhotosPicker>
        """)
        try await page.open()
        #expect(page.configuration?.selectionLimit == 1 && page.configuration?.filter == nil)
        #expect(await waitUntil { page.files.session.debugDiagnostics.filter { $0.code == "FYRE-ATTR-001" }.count == 4 })
        await page.close()
    }

    @Test("In a form, it is a file field: `required` holds the form back, and then the server gets the photo")
    func inForm() async throws {
        let page = try await PickerPage(PickerPage.form(#"required="true""#))
        page.files.press("send")
        // The user sees the message at the button, and then presses it. On a Mac, the picker closes the popover.
        #expect(await waitUntil { page.files.session.wrongValues.control?.wrongValue?.messageFrame != nil })
        try await page.open()
        try await page.choose(["a.png"])
        #expect(await page.send() == [
            FormPart(name: "photo", fileName: "a.png", type: "image/png", content: Data("Photo a.png".utf8)),
        ])
        await page.close()
    }

    @Test("`reset` takes the photo away")
    func resets() async throws {
        let page = try await PickerPage(PickerPage.form())
        try await page.open()
        try await page.choose(["a.png"])
        page.files.press("reset")
        #expect(await page.send() == [FormPart(name: "photo", fileName: "", type: "application/octet-stream", content: Data())])
        await page.close()
    }

    @Test("A disabled fieldset turns it off, and the form leaves it out")
    func disabledFieldset() async throws {
        let page = try await PickerPage("""
        <WebForm action="/send" method="post" enctype="multipart/form-data">
            <VStack disabled="true"><PhotosPicker name="photo">Choose</PhotosPicker></VStack>
            <TextField name="note" value="Hello" /><Button id="send" type="submit">Send</Button>
        </WebForm>
        """)
        let button = try #require(await page.button())
        #expect(!button.isEnabled)
        _ = button.press()
        #expect(await waitUntilStill { page.picker == nil } == true)
        #expect(await page.send().map(\.name) == ["note"])
        await page.close()
    }
}

/// A page with a `<PhotosPicker>`, whose button the test presses.
@MainActor
private final class PickerPage {
    let files: FilePage
    private let library: EmptyPhotoPicker

    init(_ element: String, registry: FyreElementRegistry = .standard()) async throws {
        library = try EmptyPhotoPicker()
        files = try await FilePage(element, registry: registry)
    }

    func button() async -> AccessibilityElement? {
        var button: AccessibilityElement?
        _ = await waitUntil {
            button = self.files.window.accessibilityElements.flatMap(\.all).first { $0.label == "Choose" }
            return button != nil
        }
        return button
    }

    var picker: PHPickerViewController? { files.window.photoPicker }
    var configuration: PHPickerConfiguration? { picker?.configuration }
    var events: [FilePage.Event] { files.events }

    /// The picker inside of the page, as `.inline` shows it.
    var inlinePicker: PHPickerViewController? {
        var views = [files.window.window.contentView].compactMap(\.self)
        while let view = views.popLast() {
            if let picker = view.nextResponder as? PHPickerViewController { return picker }
            views += view.subviews
        }
        return nil
    }

    /// Presses the button, and waits for the picker.
    func open() async throws {
        #expect(try #require(await button()).press())
        #expect(await waitUntilStill { self.picker?.view.window?.frame } != nil)
    }

    func photo(_ name: String) throws -> SlowPhoto { SlowPhoto(try files.file(name, "Photo \(name)")) }

    /// Chooses photos in the open picker, lets them arrive, and waits until the picker has closed.
    func choose(_ names: [String]) async throws {
        let photos = try names.map(photo)
        let count = events.count
        try files.window.choose(photos.map(\.provider))
        #expect(await waitUntil { photos.allSatisfy(\.isLoading) })
        for photo in photos { photo.arrive() }
        #expect(await waitUntil { self.picker == nil && self.events.count > count })
    }

    /// A form with a `<PhotosPicker>` for the photo.
    static func form(_ attributes: String = "") -> String {
        """
        <WebForm action="/send" method="post" enctype="multipart/form-data">
            <PhotosPicker name="photo" \(attributes)>Choose</PhotosPicker>
            <Button id="send" type="submit">Send</Button><Button id="reset" type="reset">Start Again</Button>
        </WebForm>
        """
    }

    /// Presses "Send", and returns what the server gets.
    func send() async -> [FormPart] {
        files.press("send")
        #expect(await waitUntil { self.files.requests.count == 1 }, "\(files.session.lastNavigationError ?? "")")
        return files.requests.last?.formParts ?? []
    }

    func close() async {
        await files.close()
        library.close()
    }
}
#endif
