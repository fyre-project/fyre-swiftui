#if os(macOS) || os(iOS) || os(visionOS)
import Foundation
import Testing
import FyreBridge
@testable import FyreSwiftUI
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// A photo can still be in iCloud when the user chooses it. SwiftUI's own picker opens here, but never with the photos of
/// whoever runs the test.
@MainActor
@Suite("Photos that still load", .oneAtATime)
struct PhotoLoadingTests {
    /// Nothing is sent if the user has chosen nothing. The standard wants an empty file for that.
    private static let nothing = [FormPart(name: "photo", fileName: "", type: "application/octet-stream", content: Data())]

    @Test("The picker stays open until the photos are there, so nobody can send the form without them")
    func waits() async throws {
        let page = try await PhotoForm(", maxSelectionCount: 3")
        let photos = [try page.photo("a.png"), try page.photo("b.png")]
        try await page.open()
        // The user can tap "Add" again. That changes nothing.
        for _ in 1...2 { try page.choose(photos) }
        #expect(await waitUntil { photos.allSatisfy(\.isLoading) })
        photos[1].arrive()
        #expect(await page.isStillOpen())
        #expect(page.events.isEmpty)

        photos[0].arrive()
        #expect(await waitUntil { !page.isOpen })
        #expect(await page.heard(2).map(\.name) == ["change", "dismiss"])
        #expect(page.events.first?.files.map(\.name) == ["a.png", "b.png"])
        #expect(await page.send().map(\.content) == [Data("Photo a.png".utf8), Data("Photo b.png".utf8)])
        await page.close()
    }

    @Test("With `.continuous`, each photo loads as soon as the user taps it, and \"Done\" waits for the last ones")
    func continuous() async throws {
        let page = try await PhotoForm(", maxSelectionCount: 3, selectionBehavior: .continuous")
        let photos = try ["a.png", "b.png", "c.png"].map(page.photo)
        try await page.open()
        try page.choose([photos[0], photos[1]])
        #expect(await waitUntil { photos[0].isLoading && photos[1].isLoading })
        // The user takes the second one away again.
        try page.choose([photos[0], photos[2]])
        #expect(await waitUntil { photos[1].isCancelled && photos[2].isLoading })
        // For SwiftUI, the same photos once more are a tap on "Done".
        try page.choose([photos[0], photos[2]])
        #expect(await page.isStillOpen())
        #expect(page.events.isEmpty)

        for photo in photos { photo.arrive() }
        #expect(await waitUntil { !page.isOpen })
        #expect(await page.heard(2).map(\.name) == ["change", "dismiss"])
        #expect(page.events.first?.files.map(\.name) == ["a.png", "c.png"])
        await page.close()
    }

    #if compiler(>=6.4.4)
    @available(iOS 27.3, macOS 27.3, visionOS 27.3, *)
    @Test("A page that closes the picker and sends the form when the user taps \"Add\" already has the photo")
    func primaryAction() async throws {
        let page = try await PhotoForm(and: ".photosPickerAutomaticDismissDisabled().photosPickerOnPrimaryAction(added)")
        let photo = try page.photo("a.png")
        try await page.open()
        try page.choose([photo])
        #expect(await waitUntil { photo.isLoading })
        #expect(await page.isStillOpen())
        #expect(page.events.isEmpty)

        photo.arrive()
        #expect(await page.heard(2).map(\.name) == ["change", "added"])
        // Only the page closes this one.
        #expect(page.isOpen)
        page.set("choosing", to: "false")
        #expect(await page.send().map(\.fileName) == ["a.png"])
        #expect(await waitUntil { !page.isOpen })
        await page.close()
    }

    @available(iOS 27.3, macOS 27.3, visionOS 27.3, *)
    @Test("If the user taps \"Cancel\" while a photo loads, the page does not hear of \"Add\"")
    func secondaryAction() async throws {
        let page = try await PhotoForm(and: ".photosPickerOnPrimaryAction(added).photosPickerOnSecondaryAction(cancelled)")
        let photo = try page.photo("a.png")
        try await page.open()
        try page.choose([photo])
        #expect(await waitUntil { photo.isLoading })
        try page.choose([])
        #expect(await waitUntil { !page.isOpen && photo.isCancelled })
        photo.arrive()
        #expect(try await page.eventsSoFar().map(\.name) == ["dismiss", "cancelled"])
        await page.close()
    }
    #endif

    /// The system removes the copy of a photo very early if the client asks for the original.
    @Test("Of 100 photos at once, all arrive")
    func manyPhotos() async throws {
        let page = try await PhotoForm(", maxSelectionCount: 100")
        let photos = try (1...100).map { try page.photo("\($0).png") }
        try await page.open()
        try page.choose(photos)
        #expect(await waitUntil { photos.allSatisfy(\.isLoading) })
        for photo in photos { photo.arrive() }
        #expect(await page.heard(2).first?.files.map(\.name) == (1...100).map { "\($0).png" })
        #expect(await page.send().map(\.content) == (1...100).map { Data("Photo \($0).png".utf8) })
        await page.close()
    }

    @Test("If a photo cannot be loaded, the picker closes, the page hears that, and the others do not load for nobody")
    func missingPhoto() async throws {
        let page = try await PhotoForm(", maxSelectionCount: 3")
        let photos = [try page.photo("a.png"), try page.photo("b.png")]
        try await page.open()
        try page.choose(photos)
        #expect(await waitUntil { photos.allSatisfy(\.isLoading) })
        photos[0].fail()
        #expect(await waitUntil { !page.isOpen && photos[1].isCancelled })
        #expect(await page.heard(2).map(\.name) == ["change", "dismiss"])
        #expect(page.events.first?.fields["success"] as? Bool == false)
        #expect(await page.send() == Self.nothing)
        await page.close()
    }

    enum End: CaseIterable {
        case userCancels, pageCloses, pageGoes, elementGoes
    }

    @Test("When nobody waits for the photo any more, the picker closes, and nothing comes later", arguments: End.allCases)
    func ends(end: End) async throws {
        let page = try await PhotoForm()
        let photo = try page.photo("a.png")
        try await page.open()
        try page.choose([photo])
        #expect(await waitUntil { photo.isLoading })
        switch end {
        case .userCancels: try page.choose([])
        case .pageCloses: page.set("choosing", to: "false")
        case .pageGoes: await page.goOn()
        case .elementGoes: try page.removeElement()
        }
        #expect(await waitUntil { !page.isOpen })
        #expect(await waitUntil { photo.isCancelled })
        photo.arrive()
        let events = try await page.eventsSoFar().map(\.name)
        switch end {
        case .userCancels: #expect(events == ["dismiss"])
        case .pageCloses: #expect(events.isEmpty)
        // SwiftUI can still say that the picker has closed. But no page has the element any more, so none hears it.
        case .pageGoes, .elementGoes: #expect(!events.contains("change"), "\(events)")
        }
        await page.close()
    }

    @Test("After \"Cancel\", the user can choose the same photo again")
    func secondTry() async throws {
        let page = try await PhotoForm()
        let photo = try page.photo("a.png")
        try await page.open()
        try page.choose([photo])
        #expect(await waitUntil { photo.isLoading })
        try page.choose([])
        #expect(await waitUntil { !page.isOpen && photo.isCancelled })
        page.set("choosing", to: "false")

        let again = try page.photo("a.png")
        try await page.open()
        try page.choose([again])
        #expect(await waitUntil { again.isLoading })
        again.arrive()
        #expect(await page.heard(3).map(\.name) == ["dismiss", "change", "dismiss"])
        #expect(await page.send().map(\.fileName) == ["a.png"])
        await page.close()
    }

    /// The engine takes the files out of the form, and the page takes away what it shows itself.
    @Test("After `reset`, no photo is selected in the picker, if the page empties its attribute")
    func reset() async throws {
        let page = try await PhotoForm()
        try await page.open()
        #expect(page.selected == [])
        try await page.chooseAndWait(page.photo("a.png"))
        page.set("choosing", to: "false")
        page.set("chosen", to: try #require(page.events.first?.fields["value"] as? String))
        try await page.open()
        #expect(page.selected == ["a.png"])
        page.set("choosing", to: "false")
        #expect(await waitUntil { !page.isOpen })

        // photo.form.addEventListener("reset", () => { photo.removeAttribute("chosen"); … });
        page.press("reset")
        page.removeAttribute("chosen")
        try await page.open()
        #expect(page.selected == [])
        // So the user can choose the same one again.
        try await page.chooseAndWait(page.photo("a.png"))
        #expect(await page.send().map(\.content) == [Data("Photo a.png".utf8)])
        await page.close()
    }
}

/// A form with a `photosPicker`, as a page writes it.
@MainActor
private final class PhotoForm {
    private let files: FilePage
    private let library: EmptyPhotoPicker

    private static let style = "photosPicker(isPresented: attr(choosing), selection: attr(chosen), matching: .images"

    init(_ arguments: String = "", and modifiers: String = "") async throws {
        library = try EmptyPhotoPicker()
        files = try await FilePage("""
        <WebForm action="/send" method="post" enctype="multipart/form-data">
            <Button id="photo" name="photo" choosing="false" style="\(Self.style)\(arguments))\(modifiers)">Photo</Button>
            <Button id="send" type="submit">Send</Button><Button id="reset" type="reset">Undo All Changes</Button>
        </WebForm>
        """)
    }

    func photo(_ name: String) throws -> SlowPhoto { SlowPhoto(try files.file(name, "Photo \(name)")) }

    // MARK: The picker

    var isOpen: Bool { files.window.photoPicker != nil }

    /// The page opens the picker. SwiftUI does not close what is still opening.
    func open() async throws {
        set("choosing", to: "true")
        #if os(macOS)
        #expect(await waitUntilStill { self.files.window.photoPicker?.view.window?.frame } != nil)
        #else
        #expect(await waitUntil {
            self.isOpen && self.files.window.hosting.presentedViewController?.isBeingPresented == false
        })
        #endif
    }

    func choose(_ photos: [SlowPhoto]) throws { try files.window.choose(photos.map(\.provider)) }

    /// Chooses a photo that comes at once, and waits until the picker has closed.
    func chooseAndWait(_ photo: SlowPhoto) async throws {
        let count = events.count
        try choose([photo])
        #expect(await waitUntil { photo.isLoading })
        photo.arrive()
        #expect(await waitUntil { !self.isOpen && self.events.count == count + 2 })
    }

    /// Which photos the picker shows as selected when it opens.
    var selected: [String]? { files.window.photoPicker?.configuration.preselectedAssetIdentifiers }

    /// SwiftUI needs a moment to close the picker.
    func isStillOpen() async -> Bool { await waitUntilStill { self.isOpen } == true }

    // MARK: The page

    func set(_ name: String, to value: String) { files.set(name, to: value, on: "photo") }

    func removeAttribute(_ name: String) {
        guard let node = files.node("photo") else { return }
        files.host.emitOps(tabID: files.session.id, ops: [.removeAttribute(nodeID: node.id, name: name)])
    }

    func press(_ id: String) { files.press(id) }

    func goOn() async { await files.show("<Text>Next</Text>") }

    func removeElement() throws {
        files.host.emitOps(tabID: files.session.id, ops: [.removeNode(nodeID: try #require(files.node("photo")).id)])
    }

    var events: [FilePage.Event] { files.events }

    /// What the page has heard as soon as there are `count` events.
    func heard(_ count: Int) async -> [FilePage.Event] {
        #expect(await waitUntil { self.events.count >= count })
        return events
    }

    /// Everything that the page has heard until now.
    func eventsSoFar() async throws -> [FilePage.Event] {
        files.session.dispatchCustomEvent(try #require(files.session.store.root).id, name: "later", detailJSON: "{}")
        #expect(await files.event("later") != nil)
        return events.dropLast()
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
