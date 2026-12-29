import CoreText
import Foundation
import SwiftUI
import Synchronization
import Testing
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// Which fonts a page has, and for how long.
@MainActor
@Suite("Fonts of a page", .oneAtATime)
struct PageFontsTests {
    private static let regular = "https://app.example/regular.ttf"
    private static let light = "https://app.example/light.ttf"
    private static let bold = "https://app.example/bold.ttf"
    private static let italic = "https://app.example/italic.ttf"
    /// How wide the letter in each file is.
    private static let files = [regular: BoxFont.file(), light: BoxFont.file(width: 500)]
    private static let paragraph = """
    The parcel has left our warehouse in Boston and is on its way to you. You will get a message as soon as the driver is near \
    your street, usually about thirty minutes before the delivery. If nobody is at home, the driver leaves the parcel with a \
    neighbor or takes it to the next shop, where it waits for ten days.
    """

    // MARK: - One Font for Each Element

    /// A script can do this 60 times a second.
    @Test("A font that gets a new address again and again leaves nothing behind")
    func manyAddresses() async throws {
        let addresses = (1...100).map { "https://app.example/\($0).ttf" }
        let files = Dictionary(uniqueKeysWithValues: addresses.enumerated().map { index, address in
            (address, BoxFont.file(width: UInt16(10 * (index + 1))))
        })
        let app = FontApp(files: files)
        let other = try await app.registry.loadFile(
            for: FyreFontFacePayload(tabID: 1, descriptor: FyreFontFaceDescriptor(family: "Other"), data: BoxFont.file()), on: .page()
        )
        let folder = other.font.fileURL.deletingLastPathComponent()
        let tab = try await app.openTab()
        tab.show(page: 1, elements: [2])

        var names: [String] = []
        for (index, address) in addresses.enumerated() {
            tab.name("Brand", address, for: 2)
            #expect(await waitUntil { tab.width(of: "Brand") == Double(10 * (index + 1)) })
            names.append(tab.coreTextName(of: "Brand"))
        }
        // SwiftUI never looks again for a name that it knows, so none may come twice.
        #expect(Set(names).count == 100)
        #expect(await waitUntil { app.registry.registeredFontCount == 2 })
        #expect(await waitUntil { names.filter(FontApp.isInCoreText) == [names[99]] })
        let remaining = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        #expect(remaining.count == 2, "\(remaining)")
        withExtendedLifetime(other) {}
        await app.close()
    }

    @Test("A text keeps its font until the new one is there, unless the font gets another name")
    func newAddress() async throws {
        let app = FontApp(files: [Self.regular: BoxFont.file()])
        let tab = try await app.openTab()
        tab.show(page: 1, elements: [2])
        tab.name("Brand", Self.regular, for: 2)
        #expect(await waitUntil { tab.width(of: "Brand") == 2000 })

        tab.name("Brand", Self.light, for: 2)
        #expect(await waitUntil { app.server.requests == [Self.regular, Self.light] })
        #expect(tab.width(of: "Brand") == 2000)
        app.server.deliver(BoxFont.file(width: 500), at: Self.light)
        #expect(await waitUntil { tab.width(of: "Brand") == 500 })

        tab.name("Headline", Self.light, for: 2)
        #expect(tab.width(of: "Brand") == nil)
        #expect(tab.width(of: "Headline") == 500)

        app.server.deliver(Data("no font".utf8), at: "https://app.example/picture.png")
        tab.name("Headline", "https://app.example/picture.png", for: 2)
        #expect(await waitUntil { tab.width(of: "Headline") == nil })
        #expect(await waitUntil { app.host.fontEvents == ["load 2", "load 2", "load 2", "error 2"] })
        await app.close()
    }

    @Test("When an element goes, the next font with the same name counts, and an element counts more than a stylesheet")
    func sameName() async throws {
        let app = FontApp(files: [
            "https://app.example/2.ttf": BoxFont.file(width: 1000), "https://app.example/3.ttf": BoxFont.file(width: 1500),
            // The name in this file says when it is there.
            "https://app.example/rule.ttf": BoxFont.file(named: "Written", width: 500),
        ])
        let tab = try await app.openTab()
        tab.show(page: 1, elements: [2, 3])
        tab.name("Brand", "https://app.example/2.ttf", for: 2)
        tab.name("Brand", "https://app.example/3.ttf", for: 3)
        tab.name("Brand", "https://app.example/rule.ttf")
        #expect(await waitUntil { app.host.fontEvents.count == 2 && tab.width(of: "Written") == 500 })

        #expect(tab.width(of: "Brand") == 1500)
        tab.send([.removeNode(nodeID: 3)])
        #expect(tab.width(of: "Brand") == 1000)
        tab.send([.removeNode(nodeID: 2)])
        #expect(tab.width(of: "Brand") == 500)
        #expect(await waitUntil { app.registry.registeredFontCount == 1 })
        await app.close()
    }

    /// The client does not see the `<head>`.
    @Test("A font from the head goes with its element, too, if a script has moved that to the body")
    func movedFromHead() async throws {
        let app = FontApp(files: Self.files)
        let tab = try await app.openTab()
        tab.show(page: 1)
        tab.name("Brand", Self.regular, for: 90)
        #expect(await waitUntil { tab.width(of: "Brand") == 2000 })
        let element = FyreSubtreeNode(id: 90, kind: .element, tagName: "FontFace")
        tab.send([.insertSubtree(parentID: 1, previousSiblingID: nil, node: element)])
        #expect(tab.width(of: "Brand") == 2000)
        tab.send([.removeNode(nodeID: 90)])
        #expect(tab.width(of: "Brand") == nil)
        await app.close()
    }

    @Test("The font of an element without a name is an error, and nobody loads it")
    func noName() async throws {
        let app = FontApp(files: Self.files)
        let tab = try await app.openTab()
        tab.show(page: 1, elements: [2])
        let diagnostics = await captureDiagnostics { tab.name("  ", Self.regular, for: 2) }
        #expect(diagnostics.map(\.code) == ["FYRE-FONT-001"])
        #expect(await waitUntil { app.host.fontEvents == ["error 2"] })
        #expect(app.server.requests == [])
        await app.close()
    }

    @Test("With `display: block`, a text waits for its font, but not for ever")
    func blockDisplay() async throws {
        for (timeout, isPatient) in [(Duration.seconds(600), true), (.milliseconds(1), false)] {
            let app = FontApp(blockDisplayTimeout: timeout)
            let tab = try await app.openTab()
            tab.show(page: 1, elements: [2])
            tab.name("Brand", Self.regular, for: 2, display: .block)
            #expect(await waitUntil { tab.hidesText("Brand") == isPatient })
            #expect(tab.width(of: "Brand") == nil)

            app.server.deliver(BoxFont.file(), at: Self.regular)
            #expect(await waitUntil { tab.width(of: "Brand") == 2000 })
            #expect(!tab.hidesText("Brand"))

            // The text already has a font, so it does not have to hide.
            tab.name("Brand", Self.light, for: 2, display: .block)
            #expect(!tab.hidesText("Brand"))
            app.server.deliver(BoxFont.file(width: 500), at: Self.light)
            #expect(await waitUntil { tab.width(of: "Brand") == 500 })
            await app.close()
        }
    }

    @Test("With `display: block`, a text stays hidden until the client has put the files of its family together")
    func blockDisplayOfFamily() async throws {
        let app = FontApp(blockDisplayTimeout: .seconds(600))
        let tab = try await app.openTab()
        tab.show(page: 1, elements: [2, 3])
        tab.name("Brand", Self.regular, for: 2, display: .block)
        tab.name("Brand", Self.bold, for: 3, weight: .bold, display: .block)
        #expect(tab.hidesText("Brand"))
        app.server.deliver(BoxFont.file(), at: Self.regular)
        app.server.deliver(BoxFont.file(width: 1000, isBold: true), at: Self.bold)
        #expect(await waitUntil { app.host.fontEvents.count == 2 })
        // The first text that asks for the font lets the client begin.
        #expect(tab.hidesText("Brand"))
        #expect(await waitUntil { !tab.hidesText("Brand") })
        #expect(tab.width(of: "Brand") == 2000)
        #expect(tab.widthInBoldStack(of: "Brand") == 1000)
        await app.close()
    }

    /// The time counts for each font by itself, as in a browser (CSS Fonts 4, section 3.2).
    @Test("With `display: block`, a text only waits for the font that it needs", arguments: [FyreFontWeight.regular, .bold])
    func blockDisplayOfOneFont(first: FyreFontWeight) async throws {
        let app = FontApp(blockDisplayTimeout: .seconds(600))
        let tab = try await app.openTab()
        tab.show(page: 1, elements: [2, 3])
        tab.name("Brand", Self.regular, for: 2, display: .block)
        tab.name("Brand", Self.bold, for: 3, weight: .bold, display: .block)
        func deliver(_ weight: FyreFontWeight) {
            if weight == .bold {
                app.server.deliver(BoxFont.file(width: 1000, isBold: true), at: Self.bold)
            } else {
                app.server.deliver(BoxFont.file(), at: Self.regular)
            }
        }
        func isHidden(_ weight: FyreFontWeight) -> Bool { tab.hidesText("Brand", weight: weight) }
        let second: FyreFontWeight = first == .bold ? .regular : .bold

        deliver(first)
        #expect(await waitUntil { !isHidden(first) })
        #expect(isHidden(second))
        deliver(second)
        #expect(await waitUntil { !isHidden(second) })
        #expect([.regular, .bold].map { tab.width(of: "Brand", weight: $0) } == [2000, 1000])
        await app.close()
    }

    @Test("While no font of a family is there, only the texts wait whose own font has `display: block`", arguments: [true, false])
    func differentDisplays(isBoldFontBlocking: Bool) async throws {
        let app = FontApp(blockDisplayTimeout: .seconds(600))
        let tab = try await app.openTab()
        tab.show(page: 1)
        tab.name("Brand", Self.regular, display: isBoldFontBlocking ? .swap : .block)
        tab.name("Brand", Self.bold, weight: .bold, display: isBoldFontBlocking ? .block : .swap)
        #expect(tab.hidesText("Brand") == !isBoldFontBlocking)
        #expect(tab.hidesText("Brand", weight: .bold) == isBoldFontBlocking)
        #expect(tab.hidesText("Brand", inBoldStack: true) == isBoldFontBlocking)
        await app.close()
    }

    /// The pictures of an icon font are at places that no other font uses.
    @Test("With `display: block`, nothing of a text appears in another font, whatever language it is", arguments: [
        "Orders: 12", "Заказы", "漢字", "한국어", "مرحبا", "สวัสดี", "नमस्ते", "\u{E001}\u{F8FF}", "\u{F0001}",
    ])
    func waitingLanguages(text: String) async throws {
        let app = FontApp(blockDisplayTimeout: .seconds(600))
        let tab = try await app.openTab()
        tab.show(page: 1)
        tab.name("Brand", Self.regular, display: .block)
        let view = SwiftUI.Text(text).font(.custom(tab.coreTextName(of: "Brand"), fixedSize: 20))
        for isBold in [false, true] {
            let drawing = await renderedDrawing(of: SwiftUI.HStack { view }.bold(isBold), allowBlank: true)
            #expect(drawing?.isBlank == true)
        }
        await app.close()
    }

    @Test("A bold text shows the regular font if the bold one swaps, takes too long, or is not there", arguments: [
        (.swap, .seconds(600), nil), (.block, .milliseconds(1), nil), (.block, .seconds(600), Data("no font".utf8)),
    ] as [(FyreFontDisplay, Duration, Data?)])
    func noBlockDisplay(display: FyreFontDisplay, timeout: Duration, answer: Data?) async throws {
        let app = FontApp(files: [Self.regular: BoxFont.file()], blockDisplayTimeout: timeout)
        let tab = try await app.openTab()
        tab.show(page: 1, elements: [2, 3])
        tab.name("Brand", Self.regular, for: 2, display: .block)
        tab.name("Brand", Self.bold, for: 3, weight: .bold, display: display)
        if let answer { app.server.deliver(answer, at: Self.bold) }
        #expect(await waitUntil { tab.width(of: "Brand", weight: .bold) == 2000 && !tab.hidesText("Brand", weight: .bold) })
        #expect(await waitUntil { !tab.hidesText("Brand", inBoldStack: true) })
        #expect(tab.widthInBoldStack(of: "Brand") == 2000)
        await app.close()
    }

    /// As in CSS Fonts 4, section 3.2, "invisible fallback font face".
    @Test("With `display: block`, a text in a bold stack waits in the space of the regular font", arguments: [true, false])
    func blockDisplayInBoldStack(isBoldFontThere: Bool) async throws {
        let app = FontApp(files: [Self.regular: BoxFont.file()], blockDisplayTimeout: .seconds(600))
        let tab = try await app.openTab()
        tab.show(page: 1, elements: [2, 3])
        tab.name("Brand", Self.regular, for: 2, display: .block)
        tab.name("Brand", Self.bold, for: 3, weight: .bold, display: .block)
        #expect(await waitUntil { !tab.hidesText("Brand") })
        #expect(tab.hidesText("Brand", inBoldStack: true))
        #expect(tab.widthInBoldStack(of: "Brand") == 2000)

        let answer = isBoldFontThere ? BoxFont.file(width: 1000, isBold: true) : Data("no font".utf8)
        app.server.deliver(answer, at: Self.bold)
        #expect(await waitUntil { !tab.hidesText("Brand", inBoldStack: true) })
        #expect(tab.widthInBoldStack(of: "Brand") == (isBoldFontThere ? 1000 : 2000))
        // The page asks for both at the same time.
        #expect(app.server.requests.sorted() == [Self.bold, Self.regular])
        tab.send([.removeNode(nodeID: 2), .removeNode(nodeID: 3)])
        #expect(await waitUntil { app.registry.registeredFontCount == 0 })
        await app.close()
    }

    #if os(macOS)
    @Test("A text that waits for its first font takes the space that it would take in the font that SwiftUI shows otherwise")
    func spaceWithoutFont() async throws {
        let app = FontApp(blockDisplayTimeout: .seconds(600))
        let tab = try await app.openTab()
        tab.show(page: 1)
        tab.name("Brand", Self.regular, display: .block)
        for (text, width) in [("Orders", nil), (Self.paragraph, 320)] as [(String, CGFloat?)] {
            let sizes = [tab.coreTextName(of: "Brand"), "There is no such font"].map { name in
                let view = SwiftUI.Text(text).font(.custom(name, fixedSize: 17)).frame(width: width)
                return ImageRenderer(content: view).cgImage.map { CGSize(width: $0.width, height: $0.height) }
            }
            #expect(sizes[0] == sizes[1])
        }
        await app.close()
    }

    /// With Arial at 17 points, "Orders" is 52 points wide while it waits, and 56 with the bold font. The paragraph is 152 and
    /// then 171 points high. So both jump as far as with a regular font that everybody sees.
    @Test("A text that waits for its bold font is as large as one that has only the regular font")
    func spaceOfWaitingText() async throws {
        let fonts = URL(filePath: "/System/Library/Fonts/Supplemental")
        let files = try ["Arial.ttf", "Arial Bold.ttf"].map { try Data(contentsOf: fonts.appending(path: $0)) }
        let app = FontApp(files: [Self.regular: files[0]], blockDisplayTimeout: .seconds(600))
        let (withoutBoldFont, waiting) = (try await app.openTab(), try await app.openTab())
        for tab in [withoutBoldFont, waiting] {
            tab.show(page: 1)
            tab.name("Brand", Self.regular)
        }
        waiting.name("Brand", Self.bold, weight: .bold, display: .block)
        #expect(await waitUntil {
            [withoutBoldFont, waiting].allSatisfy { $0.width(of: "Brand") != nil && !$0.hidesText("Brand") }
        })
        #expect(waiting.hidesText("Brand", inBoldStack: true))

        func sizes(on tab: FontTab) -> [CGSize?] {
            ([("Orders", nil), (Self.paragraph, 320)] as [(String, CGFloat?)]).map { text, width in
                let view = SwiftUI.Text(text).font(.custom(tab.coreTextName(of: "Brand"), fixedSize: 17)).frame(width: width)
                return ImageRenderer(content: SwiftUI.HStack { view }.bold()).cgImage.map { CGSize(width: $0.width, height: $0.height) }
            }
        }
        let regular = sizes(on: withoutBoldFont)
        #expect(sizes(on: waiting) == regular)
        app.server.deliver(files[1], at: Self.bold)
        #expect(await waitUntil { !waiting.hidesText("Brand", inBoldStack: true) })
        #expect(zip(sizes(on: waiting), regular).allSatisfy { $0 != $1 })
        await app.close()
    }

    /// Core Text takes this one, although a table is missing.
    @Test("If the client cannot make an invisible copy of the regular font, a bold text shows that until its own font is there")
    func noInvisibleFont() async throws {
        let unusualFont = BoxFont.file().replacing(Array("OS/2".utf8), with: Array("OS/X".utf8))
        let app = FontApp(files: [Self.regular: unusualFont], blockDisplayTimeout: .seconds(600))
        let tab = try await app.openTab()
        tab.show(page: 1, elements: [2, 3])
        tab.name("Brand", Self.regular, for: 2, display: .block)
        tab.name("Brand", Self.bold, for: 3, weight: .bold, display: .block)
        #expect(await waitUntil { !tab.hidesText("Brand") })
        #expect(tab.widthInBoldStack(of: "Brand") == 2000)
        #expect(!tab.hidesText("Brand", inBoldStack: true))
        #expect(!tab.hidesText("Brand", weight: .bold))

        app.server.deliver(BoxFont.file(width: 1000, isBold: true), at: Self.bold)
        #expect(await waitUntil { tab.widthInBoldStack(of: "Brand") == 1000 })
        await app.close()
    }
    #endif

    @Test("While one page waits for a font, no other page and no app gets anything of that")
    func waitingPage() async throws {
        let app = FontApp(files: [
            Self.regular: BoxFont.file(), Self.italic: BoxFont.file(width: 1500, isItalic: true),
        ], blockDisplayTimeout: .seconds(600))
        let tabs = [try await app.openTab(), try await app.openTab()]
        for tab in tabs {
            tab.show(page: 1)
            tab.name("Brand", Self.regular)
            tab.name("Brand", Self.italic, style: .italic)
            if tab.session === tabs[0].session {
                tab.name("Brand", Self.bold, weight: .bold, display: .block)
                #expect(await waitUntil { tab.width(of: "Brand") == 2000 && tab.hidesText("Brand", inBoldStack: true) })
                // Two files alone, and both together with an invisible one.
                #expect(await waitUntil { app.registry.registeredFontCount == 5 })
            }
        }
        #expect(await waitUntil { tabs[1].width(of: "Brand") == 2000 && !tabs[1].hidesText("Brand", inBoldStack: true) })
        #expect(["Brand", "Qeorgia", "Qeorgia-Bold"].filter(FontApp.isInCoreText) == [])
        #expect(tabs[0].hidesText("Brand", inBoldStack: true))

        await app.engine.closeTab(tabs[0].session)
        // The other page has two files, each of them alone and both together.
        #expect(await waitUntil { app.registry.registeredFontCount == 4 })
        #expect(!tabs[1].hidesText("Brand", inBoldStack: true))
        await app.close()
    }

    @Test("With thousands of fonts on a page, each one takes as long as on a small page", arguments: [true, false])
    func manyFonts(haveSameName: Bool) async throws {
        let app = FontApp(files: Self.files)
        let tab = try await app.openTab()
        let elements = (10..<5_010).map(FyreNodeID.init)
        tab.show(page: 1, elements: [2] + elements)
        tab.name("Brand", Self.regular, for: 2)
        #expect(await waitUntil { tab.width(of: "Brand") == 2000 })
        // The file is there, so each of them has its font at once.
        let time = processorTime {
            for element in elements { tab.name(haveSameName ? "Brand" : "Font \(element)", Self.regular, for: element) }
        }
        #expect(tab.width(of: haveSameName ? "Brand" : "Font 5009") == 2000)
        #expect(time < .seconds(5), "\(time)")
        await app.close()
    }

    // MARK: - Stylesheets

    /// Such as one for a narrow and one for a wide window.
    @Test("Of two rules with the same name, the one that has come last counts, and none loads twice")
    func rulesThatTakeTurns() async throws {
        let app = FontApp(files: Self.files)
        let tab = try await app.openTab()
        tab.show(page: 1)
        tab.name("Brand", Self.regular)
        #expect(await waitUntil { tab.width(of: "Brand") == 2000 })
        tab.name("Brand", Self.light)
        #expect(await waitUntil { tab.width(of: "Brand") == 500 })
        for _ in 1...3 {
            tab.name("Brand", Self.regular)
            #expect(tab.width(of: "Brand") == 2000)
            tab.name("Brand", Self.light)
            #expect(tab.width(of: "Brand") == 500)
        }
        #expect(app.server.requests == [Self.regular, Self.light])
        await app.close()
    }

    @Test("Of the fonts that nobody takes away, a page keeps the last 100", arguments: [true, false])
    func limit(isInHead: Bool) async throws {
        let app = FontApp(files: [Self.regular: BoxFont.file()])
        let tab = try await app.openTab()
        tab.show(page: 1, elements: [2])
        tab.name("Brand", Self.regular, for: 2)
        for number in 1...150 {
            app.server.deliver(BoxFont.file(width: UInt16(number)), at: "https://app.example/\(number).ttf")
            tab.name("Font \(number)", "https://app.example/\(number).ttf", for: isInHead ? FyreNodeID(1000 + number) : 0)
        }
        #expect(await waitUntil { (51...150).allSatisfy { tab.width(of: "Font \($0)") == Double($0) } })
        #expect((1...50).allSatisfy { tab.width(of: "Font \($0)") == nil })
        #expect(await waitUntil { tab.width(of: "Brand") == 2000 })
        #expect(await waitUntil { app.registry.registeredFontCount == 101 })
        await app.close()
    }

    // MARK: - Bold and Italic

    /// SwiftUI never looks again for a font that it knows. A page can also give each file a name of its own, as an app does.
    @Test("A text that only a stack makes bold gets the bold font of the page, also when that comes later", arguments: [
        "Brand", "Brand Bold",
    ])
    func boldFromStack(nameOfBoldFont: String) async throws {
        let app = FontApp(files: Self.files)
        let tab = try await app.openTab()
        tab.show(page: 1, elements: [2, 3])
        tab.name("Brand", Self.regular, for: 2)
        tab.name(nameOfBoldFont, Self.bold, for: 3, weight: .bold)
        #expect(await waitUntil { tab.widthInBoldStack(of: "Brand") == 2000 })
        app.server.deliver(BoxFont.file(width: 1000, isBold: true), at: Self.bold)
        #expect(await waitUntil { tab.widthInBoldStack(of: "Brand") == 1000 })
        #expect(tab.width(of: "Brand") == 2000)
        #expect(tab.width(of: nameOfBoldFont, weight: .bold) == 1000)

        tab.send([.removeNode(nodeID: 3)])
        #expect(await waitUntil { tab.widthInBoldStack(of: "Brand") == 2000 })
        #expect(await waitUntil { app.registry.registeredFontCount == 1 })
        await app.close()
    }

    /// A page can give files of different families one name, and another weight than the file has. In a browser, only that counts.
    @Test("A stack finds the bold and the italic font of the page, whatever their files say about themselves", arguments: [
        // Files of different families.
        (BoxFont.file(named: "Boxbold", width: 1000, isBold: true), BoxFont.file(named: "Boxital", width: 1500, isItalic: true)),
        // Files that call themselves regular.
        (BoxFont.file(named: "Boxbold", width: 1000), BoxFont.file(named: "Boxital", width: 1500)),
        // The names of the regular file.
        (BoxFont.file(width: 1000), BoxFont.file(width: 1500)),
        // The bold font is in the italic file, and the other way round.
        (BoxFont.file(width: 1000, isItalic: true), BoxFont.file(width: 1500, isBold: true)),
    ])
    func filesOfOtherFamilies(bold: Data, italic: Data) async throws {
        let app = FontApp(files: [Self.regular: BoxFont.file(), Self.bold: bold, Self.italic: italic])
        let tab = try await app.openTab()
        tab.show(page: 1)
        tab.name("Brand", Self.regular)
        tab.name("Brand", Self.bold, weight: .bold)
        tab.name("Brand", Self.italic, style: .italic)
        // Any of the files can come first.
        #expect(await waitUntil {
            [tab.width(of: "Brand"), tab.widthInBoldStack(of: "Brand"), tab.widthInItalicStack(of: "Brand")] == [2000, 1000, 1500]
        })
        #expect(tab.width(of: "Brand", weight: .bold) == 1000)
        await app.close()
    }

    @Test("With `display: block`, a text in a bold stack also waits if the regular file calls itself bold")
    func waitingWithBoldRegularFile() async throws {
        let app = FontApp(files: [Self.regular: BoxFont.file(isBold: true)], blockDisplayTimeout: .seconds(600))
        let tab = try await app.openTab()
        tab.show(page: 1)
        tab.name("Brand", Self.regular)
        tab.name("Brand", Self.bold, weight: .bold, display: .block)
        #expect(await waitUntil { tab.width(of: "Brand") == 2000 && tab.hidesText("Brand", inBoldStack: true) })
        #expect(!tab.hidesText("Brand"))
        app.server.deliver(BoxFont.file(width: 1000), at: Self.bold)
        #expect(await waitUntil { tab.widthInBoldStack(of: "Brand") == 1000 })
        #expect(tab.width(of: "Brand") == 2000)
        await app.close()
    }

    @Test("The bold font of one page can be the regular one of another page, or both at once")
    func sameFilesWithOtherWeights() async throws {
        let app = FontApp(files: [Self.regular: BoxFont.file(), Self.bold: BoxFont.file(width: 1000, isBold: true)])
        let tabs = [try await app.openTab(), try await app.openTab(), try await app.openTab()]
        for (tab, addresses) in zip(tabs, [[Self.regular, Self.bold], [Self.bold, Self.regular], [Self.bold, Self.bold]]) {
            tab.show(page: 1)
            tab.name("Brand", addresses[0])
            tab.name("Brand", addresses[1], weight: .bold)
        }
        let widths = [[2000, 1000], [1000, 2000], [1000, 1000]] as [[Double?]]
        for (tab, widths) in zip(tabs, widths) {
            #expect(await waitUntil { [tab.width(of: "Brand"), tab.widthInBoldStack(of: "Brand")] == widths })
        }
        await app.close()
    }

    /// As Google Fonts does it.
    @Test("Two rules can lead to the same variable file, which has the bold font in it")
    func sameVariableFile() async throws {
        let app = FontApp(files: [Self.regular: BoxFont.variableFile(hasNamedWeights: false)])
        let tab = try await app.openTab()
        tab.show(page: 1)
        tab.name("Brand", Self.regular)
        tab.name("Brand", Self.regular, weight: .bold)
        #expect(await waitUntil { tab.width(of: "Brand") == 1000 })
        #expect(tab.widthInBoldStack(of: "Brand") == 1300)
        await app.close()
    }

    /// Such as with `font-weight: 100 900`. For that, the engine says 400.
    @Test("With one rule for a variable file, each text gets the same weight as in SwiftUI", arguments: [true, false])
    func variableFile(hasNamedWeights: Bool) async throws {
        let app = FontApp(files: [Self.regular: BoxFont.variableFile(hasNamedWeights: hasNamedWeights)])
        // SwiftUI never looks again for a name that it knows.
        let ownName = hasNamedWeights ? "Boxvary" : "Boxaxis"
        let ownFonts = FontsOfApp()
        defer { ownFonts.unregisterAll() }
        try ownFonts.register(BoxFont.variableFile(named: ownName, hasNamedWeights: hasNamedWeights))
        let tab = try await app.openTab()
        tab.show(page: 1)
        tab.name("Brand", Self.regular)
        #expect(await waitUntil { tab.width(of: "Brand") == 1000 })
        func widths(_ name: String) -> [Int?] {
            let stack = SwiftUI.HStack { SwiftUI.Text("A").font(.custom(name, fixedSize: 100)) }
            let weights = [.ultraLight, .thin, .light, .regular, .medium, .semibold, .bold, .heavy, .black] as [SwiftUI.Font.Weight]
            return weights.map { ImageRenderer(content: stack.fontWeight($0)).cgImage?.width }
                + [ImageRenderer(content: stack.bold()).cgImage?.width]
        }
        #expect(widths(tab.coreTextName(of: "Brand")) == widths("\(ownName)-Regular"))
        await app.close()
    }

    @Test("A rule gets exactly its weight from a variable file", arguments: [true, false])
    func weightsOfRules(hasNamedWeights: Bool) async throws {
        let app = FontApp(files: [Self.regular: BoxFont.variableFile(hasNamedWeights: hasNamedWeights)])
        let tab = try await app.openTab()
        tab.show(page: 1)
        let weights = FyreFontWeight.allCases
        for weight in weights { tab.name("Brand", Self.regular, weight: weight) }
        #expect(await waitUntil { weights.allSatisfy { tab.width(of: "Brand", weight: $0) == Double(600 + $0.rawValue) } })
        await app.close()
    }

    enum Arrival: CaseIterable {
        case regularFirst, boldFirst, together
    }

    @Test("A text in a bold stack changes only once when another file of its family comes", arguments: Arrival.allCases)
    func filesOfFamily(arrival: Arrival) async throws {
        let app = FontApp()
        let tab = try await app.openTab()
        tab.show(page: 1, elements: [2, 3])
        tab.name("Brand", Self.regular, for: 2)
        tab.name("Brand", Self.bold, for: 3, weight: .bold)

        /// What the text has shown, one after the other. It is `nil` while the page has no font for it.
        var shown: [Double?] = []
        func look() {
            let width = tab.width(of: "Brand") == nil ? nil : tab.widthInBoldStack(of: "Brand")
            if shown.last != .some(width) { shown.append(width) }
        }
        look()
        let files = [Self.regular: BoxFont.file(), Self.bold: BoxFont.file(width: 1000, isBold: true)]
        let steps = switch arrival {
        case .regularFirst: [[Self.regular], [Self.bold]]
        case .boldFirst: [[Self.bold], [Self.regular]]
        case .together: [[Self.regular, Self.bold]]
        }
        for step in steps {
            let count = app.host.fontEvents.count + step.count
            for address in step { app.server.deliver(try #require(files[address]), at: address) }
            #expect(await waitUntil { app.host.fontEvents.count == count })
            // The first text that asks for the font lets the client put the files together.
            look()
        }
        #expect(await waitUntil {
            look()
            return tab.width(of: "Brand") == 2000 && shown.last == 1000
        })
        // While its font still loads, a text shows one that is already there (CSS Fonts 4, section 3.2, "font swap period").
        #expect(shown == (arrival == .regularFirst ? [nil, 2000, 1000] : [nil, 1000]))
        tab.send([.removeNode(nodeID: 2), .removeNode(nodeID: 3)])
        #expect(await waitUntil { app.registry.registeredFontCount == 0 })
        await app.close()
    }

    /// Such as in a sheet that the user opens later.
    @Test("If the bold font is there already, the first text in a bold stack never shows the regular one")
    func firstTextAfterFonts() async throws {
        let app = FontApp(files: [Self.regular: BoxFont.file(), Self.bold: BoxFont.file(width: 1000, isBold: true)])
        let tab = try await app.openTab()
        tab.show(page: 1, elements: [2, 3])
        tab.name("Brand", Self.regular, for: 2)
        tab.name("Brand", Self.bold, for: 3, weight: .bold)
        // Core Text has each file alone and both together, before anybody has asked for the font. The page hears of it a moment later.
        #expect(await waitUntil { app.registry.registeredFontCount == 4 && tab.session.pageFiles.fonts?.unfinishedNames.isEmpty == true })
        #expect(tab.widthInBoldStack(of: "Brand") == 1000)
        #expect(!tab.hidesText("Brand", inBoldStack: true))
        await app.close()
    }

    @Test("A text in a bold stack also keeps its font when new files come faster than the client puts them together")
    func manyFilesOfFamily() async throws {
        let app = FontApp(files: [Self.bold: BoxFont.file(width: 1000, isBold: true)])
        let tab = try await app.openTab()
        tab.show(page: 1)
        tab.name("Brand", Self.bold, weight: .bold)
        #expect(await waitUntil { tab.widthInBoldStack(of: "Brand") == 1000 })
        var widths: Set<Double?> = []
        for number in 1...20 {
            let address = "https://app.example/\(number).ttf"
            app.server.deliver(BoxFont.file(width: UInt16(100 * number)), at: address)
            tab.name("Brand", address)
        }
        #expect(await waitUntil {
            widths.insert(tab.widthInBoldStack(of: "Brand"))
            return tab.width(of: "Brand") == 2000
        })
        #expect(widths == [1000])
        // Core Text has each file alone, and only the last regular one together with the bold one.
        #expect(await waitUntil { app.registry.registeredFontCount == 23 })
        await app.close()
    }

    /// Such as on a full disk.
    @Test("If the client cannot put the files of a family together, a text still gets each of them")
    func familyThatFails() async throws {
        let app = FontApp(files: [Self.regular: BoxFont.file(), Self.bold: BoxFont.file(width: 1000, isBold: true)])
        // Each of the other pages has one of the files.
        let tabs = [try await app.openTab(), try await app.openTab(), try await app.openTab()]
        for (tab, weight) in zip(tabs, [.regular, .bold] as [FyreFontWeight]) {
            tab.show(page: 1) { tab.name("Brand", weight == .bold ? Self.bold : Self.regular, weight: weight) }
            #expect(await waitUntil { tab.width(of: "Brand") != nil })
        }
        let folder = app.registry.temporaryURL(of: Data(), for: "").deletingLastPathComponent().path
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder) }

        tabs[2].show(page: 1)
        tabs[2].name("Brand", Self.regular)
        #expect(tabs[2].width(of: "Brand") == 2000)
        tabs[2].name("Brand", Self.bold, weight: .bold)
        #expect(await waitUntil { tabs[2].width(of: "Brand", weight: .bold) == 1000 })
        #expect(tabs[2].width(of: "Brand") == 2000)
        #expect(tabs[2].widthInBoldStack(of: "Brand") == 2000)

        // With a later file, the client tries it again.
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder)
        app.server.deliver(BoxFont.file(width: 500), at: Self.light)
        tabs[2].name("Brand", Self.light)
        #expect(await waitUntil { tabs[2].width(of: "Brand") == 500 })
        #expect(tabs[2].widthInBoldStack(of: "Brand") == 1000)
        await app.close()
    }

    @Test("When only one font of a family changes on the server, a text in a bold stack is never without the bold one")
    func changedFileOfFamily() async throws {
        let app = FontApp(files: [Self.regular: BoxFont.file(), Self.bold: BoxFont.file(width: 1000, isBold: true)])
        let tab = try await app.openTab()
        var widths: Set<Double?> = []
        for (index, width) in [2000, 1500, 500].enumerated() {
            app.server.deliver(BoxFont.file(width: UInt16(width)), at: Self.regular)
            tab.show(page: FyreNodeID(10 * index + 1), index: index) {
                tab.name("Brand", Self.regular)
                tab.name("Brand", Self.bold, weight: .bold)
            }
            if index == 0 { #expect(await waitUntil { tab.widthInBoldStack(of: "Brand") == 1000 }) }
            #expect(await waitUntil {
                widths.insert(tab.widthInBoldStack(of: "Brand"))
                return tab.width(of: "Brand") == Double(width)
            })
        }
        #expect(await waitUntil { tab.widthInBoldStack(of: "Brand") == 1000 })
        #expect(widths == [1000])
        // Core Text has each of the two files alone, and both together.
        tab.session.navigation.dropCoveredPages()
        #expect(await waitUntil { app.registry.registeredFontCount == 4 })
        await app.close()
    }

    // MARK: - Pages

    @Test("A font goes with the last page that uses it, and nothing changes in the views that are still there")
    func lastPage() async throws {
        let app = FontApp(files: Self.files)
        let tabs = [try await app.openTab(), try await app.openTab()]
        for tab in tabs {
            tab.show(page: 1, elements: [2])
            tab.name("Brand", Self.regular, for: 2)
            #expect(await waitUntil { tab.width(of: "Brand") == 2000 })
        }
        #expect(app.registry.registeredFontCount == 1)
        let name = tabs[0].coreTextName(of: "Brand")
        #expect(tabs[1].coreTextName(of: "Brand") == name)
        // A view keeps its element until it goes. The closed tab has none any more.
        let elements = tabs.map(\.session.store.root)

        await app.engine.closeTab(tabs[0].session)
        try await app.dropAnotherFont()
        #expect(FontApp.isInCoreText(name))
        #expect(tabs[1].width(of: "Brand") == 2000)

        await app.engine.closeTab(tabs[1].session)
        #expect(await waitUntil { app.registry.registeredFontCount == 0 })
        #expect(await waitUntil { !FontApp.isInCoreText(name) })
        #expect(zip(tabs, elements).map { $0.coreTextName(of: "Brand", on: $1) } == [name, name])
        await app.close()
    }

    @Test("Two pages that get the same file from the engine share it, until the last one goes")
    func sharedFile() async throws {
        let app = FontApp()
        let tabs = [try await app.openTab(), try await app.openTab()]
        for tab in tabs {
            tab.show(page: 1, elements: [2])
            tab.session.receiveFontFace(FyreFontFacePayload(
                tabID: tab.session.id, nodeID: 2, descriptor: FyreFontFaceDescriptor(family: "Brand"), data: BoxFont.file()
            ))
            #expect(await waitUntil { tab.width(of: "Brand") == 2000 })
        }
        #expect(app.registry.registeredFontCount == 1)
        #expect(tabs[0].coreTextName(of: "Brand") == tabs[1].coreTextName(of: "Brand"))
        await app.engine.closeTab(tabs[0].session)
        try await app.dropAnotherFont()
        #expect(tabs[1].width(of: "Brand") == 2000)
        await app.close()
    }

    @Test("A page that the user can come back to keeps its fonts, and one that is forgotten does not")
    func coveredPage() async throws {
        let app = FontApp(files: Self.files)
        let tab = try await app.openTab()
        tab.show(page: 1, elements: [2]) { tab.name("Brand", Self.regular, for: 2) }
        #expect(await waitUntil { tab.width(of: "Brand") == 2000 })
        let root = try #require(tab.session.store.root)
        let name = tab.coreTextName(of: "Brand")

        tab.show(page: 10, elements: [11], index: 1) { tab.name("Other", Self.light, for: 11) }
        #expect(await waitUntil { tab.width(of: "Other") == 500 })
        #expect(tab.width(of: "Brand") == nil)
        try await app.dropAnotherFont()
        #expect(tab.session.files(ofPageWith: root).fonts?.resolveCustomFont(family: "Brand").coreTextName == name)
        #expect(FontApp.isInCoreText(name))

        tab.session.navigation.dropCoveredPages()
        #expect(await waitUntil { app.registry.registeredFontCount == 1 })
        #expect(await waitUntil { !FontApp.isInCoreText(name) })
        await app.close()
    }

    @Test("An element of a covered page hears of its font when the user comes back")
    func fontForCoveredPage() async throws {
        let app = FontApp()
        let tab = try await app.openTab()
        tab.show(page: 1, elements: [2]) { tab.name("Brand", Self.regular, for: 2) }
        #expect(await waitUntil { app.server.requests == [Self.regular] })
        let fonts = try #require(tab.session.pageFiles.fonts)
        tab.show(page: 10, index: 1)
        app.server.deliver(BoxFont.file(), at: Self.regular)
        #expect(await waitUntil { fonts.resolveCustomFont(family: "Brand").matchedAlias })
        // Everything that the client has said before comes before this.
        tab.session.dispatchCustomEvent(10, name: "later")
        #expect(await waitUntil { app.host.fontEvents == ["later 10"] })

        tab.show(page: 1, elements: [2]) { tab.name("Brand", Self.regular, for: 2) }
        #expect(await waitUntil { app.host.fontEvents == ["later 10", "load 2"] })
        #expect(app.server.requests == [Self.regular])
        await app.close()
    }

    /// The engine names all fonts again when the user comes back.
    @Test("Between pages with the same font, no text is without it, and none draws again without a reason")
    func nextPage() async throws {
        let app = FontApp(files: Self.files)
        // The second tab still uses the fonts if the first one keeps no page.
        let tabs = [try await app.openTab(), try await app.openTab()]
        func show(page: FyreNodeID, index: Int = 0, in tab: FontTab) {
            tab.show(page: page, index: index) {
                tab.name("Brand", Self.regular)
                tab.name("Brand", Self.light, weight: .bold)
            }
        }
        for tab in tabs {
            show(page: 1, in: tab)
            #expect(await waitUntil { tab.width(of: "Brand") == 2000 && tab.width(of: "Brand", weight: .bold) == 500 })
        }

        let tab = tabs[0]
        for keepsPages in [true, false] {
            tab.session.navigation.maxCoveredPages = keepsPages ? 16 : 0
            show(page: 10, index: 1, in: tab)
            #expect(tab.width(of: "Brand") == 2000)
            #expect(tab.width(of: "Brand", weight: .bold) == 500)

            let revision = app.registry.revision(for: "Brand")
            show(page: 1, in: tab)
            #expect(tab.width(of: "Brand") == 2000)
            #expect(tab.width(of: "Brand", weight: .bold) == 500)
            if keepsPages { #expect(app.registry.revision(for: "Brand") == revision) }
        }
        await app.close()
    }

    @Test("A page uses a font of the last page at once, asks for it once, and uses a new one everywhere", arguments: [false, true])
    func changedFile(isReload: Bool) async throws {
        let app = FontApp(files: Self.files)
        let tab = try await app.openTab()
        tab.show(page: 1, elements: [2])
        tab.name("Brand", Self.regular, for: 2)
        #expect(await waitUntil { tab.width(of: "Brand") == 2000 })

        app.server.hold(Self.regular)
        tab.show(page: 10, elements: [11, 12], index: isReload ? 0 : 1, key: isReload ? "page 1" : nil) {
            tab.name("Brand", Self.regular, for: 11)
            tab.name("Headline", Self.regular, for: 12)
        }
        #expect(tab.width(of: "Brand") == 2000)
        #expect(tab.width(of: "Headline") == 2000)
        #expect(await waitUntil { app.server.requests == [Self.regular, Self.regular] })
        app.server.deliver(BoxFont.file(width: 1000), at: Self.regular)
        #expect(await waitUntil { tab.width(of: "Brand") == 1000 && tab.width(of: "Headline") == 1000 })

        // The page has asked for this one already.
        tab.name("Later", Self.regular)
        #expect(tab.width(of: "Later") == 1000)
        tab.name("Other", Self.light)
        #expect(await waitUntil { tab.width(of: "Other") == 500 })
        #expect(app.server.requests == [Self.regular, Self.regular, Self.light])
        #expect(app.host.fontEvents == ["load 2", "load 11", "load 12"])
        await app.close()
    }

    @Test("If the server does not answer, the page keeps the font, and only the next page asks again")
    func noAnswer() async throws {
        var diagnostics: [String] = []
        let token = FyreDiagnostics.addObserver { diagnostics.append($0.code) }
        defer { FyreDiagnostics.removeObserver(token) }
        let app = FontApp(files: Self.files)
        let tab = try await app.openTab()
        tab.show(page: 1)
        tab.name("Brand", Self.regular)
        #expect(await waitUntil { tab.width(of: "Brand") == 2000 })
        app.server.answer(nil, at: Self.regular)
        for count in 1...2 {
            tab.show(page: FyreNodeID(10 * count)) { tab.name("Brand", Self.regular) }
            #expect(await waitUntil { app.server.requests.count == 2 * count })
            #expect(tab.width(of: "Brand") == 2000)
            tab.name("Later", Self.regular)
            tab.name("Other", Self.light)
            #expect(await waitUntil { tab.width(of: "Other") == 500 })
            #expect(tab.width(of: "Later") == 2000)
        }
        #expect(diagnostics == [])
        await app.close()
    }

    @Test("A font that is gone from the server goes from the page, too")
    func missingFile() async throws {
        let app = FontApp(files: Self.files)
        let tab = try await app.openTab()
        tab.show(page: 1, elements: [2])
        tab.name("Brand", Self.regular, for: 2)
        #expect(await waitUntil { tab.width(of: "Brand") == 2000 })
        // As in a browser, the font on a page that says "Not found" does not count.
        app.server.answer(.file(BoxFont.file(), status: 404), at: Self.regular)
        tab.show(page: 10, elements: [11], index: 1) { tab.name("Brand", Self.regular, for: 11) }
        #expect(await waitUntil { tab.width(of: "Brand") == nil })
        tab.show(page: 20, elements: [21], index: 2) { tab.name("Brand", Self.regular, for: 21) }
        #expect(await waitUntil { app.host.fontEvents == ["load 2", "load 11", "error 21"] })
        await app.close()
    }

    @Test("A font stays for a second without a page, because the next page often wants it")
    func fontWithoutPage() async throws {
        let app = FontApp(files: Self.files)
        let tab = try await app.openTab()
        tab.session.navigation.maxCoveredPages = 0
        tab.show(page: 1) { tab.name("Brand", Self.regular) }
        #expect(await waitUntil { tab.width(of: "Brand") == 2000 })

        let start = ContinuousClock.now
        tab.show(page: 10, index: 1) { tab.name("Brand", Self.regular) }
        let isThere = tab.width(of: "Brand") == 2000
        // On a very busy machine, the second can be over by now.
        #expect(isThere || start.duration(to: .now) > .seconds(1))
        await app.close()
    }

    #if !os(watchOS)
    @MainActor
    private final class Widths {
        var all: [CGFloat] = []
    }

    @Test(
        "On the way to the next page and back, a text is never drawn without its font",
        arguments: [false, true], [.push, nil] as [FyrePresentationHint?]
    )
    func drawnWithFont(isInAddress: Bool, hint: FyrePresentationHint?) async throws {
        let address = isInAddress ? "data:font/ttf;base64,\(BoxFont.file().base64EncodedString())" : "brand.ttf"
        let host = LocalVMLMockHost()
        for (page, text) in ["one": "A", "two": "AA"] {
            host.registerRoute("/\(page)", vml: """
            <vml>
                <head><FontFace family="Brand" src="\(address)"/></head>
                <body><NavigationStack><Text style='font(.custom("Brand", fixedSize: 20))'>\(text)</Text></NavigationStack></body>
            </vml>
            """)
        }
        let widths = Widths()
        let standard = FyreElementRegistry.standard()
        let registry = FyreElementRegistry.standard()
        registry.registerView("Text", descriptor: standard.elementDescriptor(for: "Text")) { node in
            standard.renderView(for: node).onGeometryChange(for: CGFloat.self) { $0.size.width } action: { widths.all.append($0) }
        }
        let server = FileServer(files: ["https://app.example/brand.ttf": BoxFont.file()])
        server.serve(host)
        let engine = FyreEngine(host: host, registry: registry)
        let first = try #require(URL(string: "https://app.example/one"))
        let second = try #require(URL(string: "https://app.example/two"))
        let session = try await engine.openTab(url: first)
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 300, height: 200))
        #expect(await waitUntil { widths.all.last == 40 })

        widths.all = []
        session.navigate(to: second, presentationHint: hint)
        #expect(await waitUntil { session.navigation.activeURL == second && widths.all.last == 80 })
        session.goBack()
        #expect(await waitUntil { session.navigation.activeURL == first && session.pageURL == first })
        _ = await waitUntilStill {
            window.layout()
            return widths.all.count
        }
        #expect(Set(widths.all).isSubset(of: [40, 80]), "\(widths.all)")
        #expect(server.requests.count == (isInAddress ? 0 : 2))
        window.close()
        await engine.shutdown()
    }
    #endif

    @Test("What the app does with its own fonts changes nothing for a page")
    func fontsOfFontApp() async throws {
        let app = FontApp(files: Self.files)
        let tab = try await app.openTab()
        tab.show(page: 1, elements: [2, 3])
        tab.name("Brand", Self.regular, for: 2)
        #expect(await waitUntil { tab.width(of: "Brand") == 2000 })
        tab.name("Slow", "https://app.example/slow.ttf", for: 3)
        #expect(await waitUntil { app.server.requests.count == 2 })

        let ownFonts = FontsOfApp()
        try ownFonts.register(BoxFont.file(width: 1500))
        #expect(tab.width(of: "Brand") == 2000)
        ownFonts.unregisterAll()
        #expect(tab.width(of: "Brand") == 2000)
        app.server.deliver(BoxFont.file(width: 1000), at: "https://app.example/slow.ttf")
        #expect(await waitUntil { tab.width(of: "Slow") == 1000 })
        await app.close()
    }

    // MARK: - Files

    @Test("A font can go and come back at any moment")
    func goesAndComesBack() async throws {
        let registry = FontApp().registry
        let page = FyreFileUser.page()
        let font = FyreFontFacePayload(tabID: 1, descriptor: FyreFontFaceDescriptor(family: "Brand"), data: BoxFont.file())
        // The file has another name each time that Core Text gets it.
        let names = Mutex<Set<String>>([])
        let broken = Mutex<Set<String>>([])
        let end = ContinuousClock.now + .seconds(30)
        try await withThrowingTaskGroup { group in
            for _ in 1...3 {
                group.addTask {
                    while names.withLock({ $0.count < 4 }), ContinuousClock.now < end {
                        do {
                            let file = try await registry.loadFile(for: font, on: page)
                            let name = file.font.mark + file.font.postScriptNames[0]
                            names.withLock { _ = $0.insert(name) }
                            if BoxFont.width(ofFontNamed: name) != 2000 { broken.withLock { _ = $0.insert(name) } }
                            withExtendedLifetime(file) {}
                        }
                        // Sometimes nobody needs the file for a moment.
                        // swiftlint:disable:next fixed_wait
                        try await Task.sleep(for: .milliseconds(5))
                    }
                }
            }
            try await group.waitForAll()
        }
        #expect(names.withLock(\.count) >= 4)
        #expect(broken.withLock(\.self) == [])
        #expect(await waitUntil { registry.registeredFontCount == 0 })
    }
}

/// An app whose pages use fonts. The test is the engine and the server.
@MainActor
private struct FontApp {
    let host = ProgrammaticMockHost()
    let server: FileServer
    let registry: FyreFontRegistry
    let engine: FyreEngine

    init(files: [String: Data] = [:], blockDisplayTimeout: Duration = .seconds(3)) {
        server = FileServer(files: files)
        server.serve(host)
        registry = FyreFontRegistry(configuration: FyreFontRegistryConfiguration(blockDisplayTimeout: blockDisplayTimeout))
        engine = FyreEngine(host: host, fontRegistry: registry)
    }

    private static var hasWarmedTextRenderer = false

    func openTab() async throws -> FontTab {
        if !Self.hasWarmedTextRenderer {
            // Warm RenderBox's text pipeline once so `hidesText` never mistakes a cold timeout for hidden text.
            let sample = SwiftUI.HStack {
                SwiftUI.Text("A").font(.custom("There is no such font", fixedSize: 20))
                SwiftUI.Text("A").font(.custom("There is no such font", fixedSize: 20)).bold()
            }
            Self.hasWarmedTextRenderer = await renderedDrawing(of: sample) != nil
        }
        return FontTab(session: try await engine.openTab())
    }

    func close() async {
        await engine.shutdown()
    }

    /// Lets go of a font. When it is gone, everything else is that nobody has used at that moment.
    func dropAnotherFont() async throws {
        let count = registry.registeredFontCount
        let font = FyreFontFacePayload(
            tabID: 1, descriptor: FyreFontFaceDescriptor(family: "Another"), data: BoxFont.file(width: 1)
        )
        _ = try await registry.loadFile(for: font, on: .page())
        #expect(await waitUntil { registry.registeredFontCount == count })
    }

    nonisolated static func isInCoreText(_ name: String) -> Bool {
        CTFontCopyPostScriptName(CTFontCreateWithName(name as CFString, 12, nil)) as String == name
    }
}

@MainActor
private struct FontTab {
    let session: FyreTabSession

    /// Shows a page with these `<FontFace>` elements. The number of its root says which page it is. As from the engine, its
    /// `fonts` come before the navigation event. After a reload, another page has the same `key`.
    func show(
        page root: FyreNodeID, elements: [FyreNodeID] = [], index: Int = 0, key: String? = nil, fonts: () -> Void = {}
    ) {
        let url = URL(string: "https://app.example/\(root)")!
        let children = elements.map { FyreSubtreeNode(id: $0, kind: .element, tagName: "FontFace") }
        let body = FyreSubtreeNode(id: root, kind: .element, tagName: "body", children: children)
        send([.resetDocument(FyreDocument(url: url, root: body))])
        fonts()
        session.receiveNavigation(FyreNavigationEvent(
            tabID: session.id, kind: .committed, url: url, entryIndex: index, entryKey: key ?? "page \(root)", presentationHint: .push
        ))
    }

    func send(_ ops: [RenderOp]) {
        session.receiveCommit(RenderCommit(tabID: session.id, sequence: session.store.lastSequence + 1, ops: ops))
    }

    /// Names a font, as the engine does. Without an `element`, it is from a stylesheet.
    func name(
        _ family: String, _ address: String, for element: FyreNodeID = 0, weight: FyreFontWeight = .regular,
        style: FyreFontStyle = .normal, display: FyreFontDisplay = .swap
    ) {
        session.receiveFontFace(FyreFontFacePayload(
            tabID: session.id,
            nodeID: element,
            descriptor: FyreFontFaceDescriptor(
                family: family, sourceURL: URL(string: address), weight: weight, style: style, display: display
            )
        ))
    }

    /// What a text on the page gets for this name.
    func font(_ family: String, weight: FyreFontWeight = .regular, on element: FyreNode? = nil) -> FyreResolvedCustomFont {
        let fonts = FyreControlHelpers.fonts(of: element ?? session.store.root, in: session)
        return fonts!.resolveCustomFont(family: family, weight: weight)
    }

    func coreTextName(of family: String, on element: FyreNode? = nil) -> String { font(family, on: element).coreTextName }

    /// How wide SwiftUI draws the letter in a stack with `bold()`.
    func widthInBoldStack(of family: String) -> Double? {
        let text = SwiftUI.Text("A").font(.custom(coreTextName(of: family), fixedSize: 20))
        return ImageRenderer(content: SwiftUI.HStack { text }.bold()).cgImage.map { Double($0.width) * 50 }
    }

    /// The same for `italic()`.
    func widthInItalicStack(of family: String) -> Double? {
        let text = SwiftUI.Text("A").font(.custom(coreTextName(of: family), fixedSize: 20))
        return ImageRenderer(content: SwiftUI.HStack { text }.italic()).cgImage.map { Double($0.width) * 50 }
    }

    /// Whether a text shows nothing.
    func hidesText(_ family: String, weight: FyreFontWeight = .regular, inBoldStack isInBoldStack: Bool = false) -> Bool {
        let font = font(family, weight: weight)
        var text = SwiftUI.Text("A").font(.custom(font.coreTextName, fixedSize: 20))
        if weight == .bold, !font.matchedWeight { text = text.bold() }
        let image = ImageRenderer(content: SwiftUI.HStack { text }.bold(isInBoldStack)).cgImage
        return image.flatMap { Drawing($0, scale: 1) }?.isBlank != false
    }

    /// How wide the letter is, or `nil` if the page has no font with this name.
    func width(of family: String, weight: FyreFontWeight = .regular) -> Double? {
        let font = font(family, weight: weight)
        return font.matchedAlias ? BoxFont.width(ofFontNamed: font.coreTextName) : nil
    }
}
