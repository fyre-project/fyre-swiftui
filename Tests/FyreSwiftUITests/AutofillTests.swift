#if !os(watchOS)
import SwiftUI
import Synchronization
import Testing
import FyreBridge
import FyreCraneMock
@testable import FyreSwiftUI
#if SWIFT_PACKAGE
import FyreTestSupport
#endif
#if os(macOS)
import AppKit
private typealias NativeField = NSTextField
#else
import UIKit
private typealias NativeField = UITextField
#endif

/// Which keyboard a field has, and what the system offers for it. That comes from `type` and `autocomplete` (client-spec 4.5).
/// Nothing here fills in anything of the user.
@MainActor
@Suite("Autofill", .oneAtATime)
struct AutofillTests {
    /// The content type that stops the system from offering anything.
    private static let nothing = FyreTextContentType(rawValue: "")

    /// Each field name of the HTML standard, and the content type of Apple that means the same.
    private static let names: [(String, FyreTextContentType?)] = [
        ("name", .name), ("honorific-prefix", .namePrefix), ("given-name", .givenName), ("additional-name", .middleName),
        ("family-name", .familyName), ("honorific-suffix", .nameSuffix), ("nickname", .nickname), ("username", .username),
        ("new-password", .newPassword), ("current-password", .password), ("one-time-code", .oneTimeCode),
        ("organization-title", .jobTitle), ("organization", .organizationName), ("street-address", .fullStreetAddress),
        ("address-line1", .streetAddressLine1), ("address-line2", .streetAddressLine2), ("address-line3", nil),
        ("address-level4", nil), ("address-level3", .sublocality), ("address-level2", .addressCity),
        ("address-level1", .addressState), ("country", nil), ("country-name", .countryName), ("postal-code", .postalCode),
        ("cc-name", .creditCardName), ("cc-given-name", .creditCardGivenName),
        ("cc-additional-name", .creditCardMiddleName), ("cc-family-name", .creditCardFamilyName),
        ("cc-number", .creditCardNumber), ("cc-exp", .creditCardExpiration), ("cc-exp-month", .creditCardExpirationMonth),
        ("cc-exp-year", .creditCardExpirationYear), ("cc-csc", .creditCardSecurityCode), ("cc-type", .creditCardType),
        ("transaction-currency", nil), ("transaction-amount", nil), ("language", nil), ("bday", .birthdate),
        ("bday-day", .birthdateDay), ("bday-month", .birthdateMonth), ("bday-year", .birthdateYear), ("sex", nil),
        ("url", .URL), ("photo", nil), ("tel", .telephoneNumber), ("tel-country-code", nil), ("tel-national", nil),
        ("tel-area-code", nil), ("tel-local", nil), ("tel-local-prefix", nil), ("tel-local-suffix", nil),
        ("tel-extension", nil), ("email", .emailAddress), ("impp", nil), ("webauthn", .username),
    ]

    /// The words that can stand around a name, and values that the standard does not have.
    private static let values: [(String, FyreTextContentType?)] = [
        ("section-a shipping address-line1", .streetAddressLine1), ("billing cc-number", .creditCardNumber),
        ("home tel", .telephoneNumber), ("work email", .emailAddress), ("fax tel", .telephoneNumber),
        ("pager email", .emailAddress), ("section-b shipping mobile tel webauthn", .telephoneNumber),
        ("current-password webauthn", .password), (" SECTION-c  Billing NAME ", .name),
        ("on", nil), ("", nil), ("nickname name", nil), ("home name", nil), ("shipping section-a name", nil),
    ]

    @Test("A field has the content type of Apple that means the same as its `autocomplete`")
    func contentTypes() async throws {
        let values = Self.names + Self.values
        let texts = values.enumerated().map { "\($0) \($1.0)".trimmingCharacters(in: .whitespaces) }
        let fields = zip(texts, values).map { "<TextField value='\($0)' autocomplete='\($1.0)' />" }
        // In columns, so that all of them are on the screen.
        let columns = stride(from: 0, to: fields.count, by: 14).map {
            "<VStack>\(fields[$0..<min($0 + 14, fields.count)].joined())</VStack>"
        }
        let page = try await AutofillPage("<HStack>\(columns.joined())</HStack>")
        await page.expectTypes(Array(zip(texts, values.map(\.1))))
        await page.close()
    }

    @Test("The `autocomplete` of a field counts more than that of its form, and `off` of the form counts without one")
    func formAutocomplete() async throws {
        #if os(iOS) || os(visionOS)
        let editor = "<TextEditor value='editor' style='frame(height: 40)' />"
        #else
        // On a Mac, SwiftUI gives a text editor no content type.
        let editor = ""
        #endif
        let page = try await AutofillPage("""
        <VStack>
            <WebForm id="private" action="/send" autocomplete="off"><VStack>
                <TextField value="inherits" />
                <TextField value="own" autocomplete="email" />
                <TextField value="unknown" autocomplete="home name" />
                <TextField value="known" autocomplete="sex" />
                <SecureField value="secure" />
                <SecureField value="password" autocomplete="current-password" />
                \(editor)
            </VStack></WebForm>
            <TextField value="outside" form="private" />
            <TextField value="alone" />
            <WebForm action="/send" autocomplete="on"><VStack>
                <TextField value="on" />
                <TextField value="quiet" autocomplete="off" />
            </VStack></WebForm>
            <WebForm action="/send" autocomplete="OFF"><TextField value="shout" /></WebForm>
        </VStack>
        """)
        await page.expectTypes([
            ("inherits", Self.nothing), ("own", .emailAddress), ("unknown", Self.nothing), ("known", nil),
            ("secure", Self.nothing), ("password", .password), ("outside", Self.nothing), ("alone", nil), ("on", nil),
            ("quiet", Self.nothing), ("shout", Self.nothing),
        ])
        #if os(iOS) || os(visionOS)
        #expect(await waitUntil { page.editor("editor")?.autofillType == Self.nothing })
        #endif
        await page.close()
    }

    #if !os(macOS)
    @Test("`type` chooses the keyboard, and the user writes an address without capital letters and corrections")
    func keyboards() async throws {
        let keyboards: [(String, UIKeyboardType)] = [
            ("email", .emailAddress), ("tel", .phonePad), ("url", .URL), ("number", .numbersAndPunctuation),
            ("search", .webSearch), ("text", .default), ("EMAIL", .emailAddress),
        ]
        let types = keyboards.map { "<TextField type='\($0.0)' />" }.joined()
        let page = try await AutofillPage("<VStack><TextField />\(types)</VStack>")
        let fields = page.fields
        try #require(fields.count == keyboards.count + 1)
        let plain = fields[0]
        // SwiftUI may set them a moment after the fields appear.
        _ = await waitUntil { fields.dropFirst().map(\.keyboardType) == keyboards.map(\.1) }
        #expect(plain.keyboardType == .default)
        for ((type, keyboard), field) in zip(keyboards, fields.dropFirst()) {
            let isAddress = ["email", "url", "EMAIL"].contains(type)
            #expect(field.keyboardType == keyboard, "\(type)")
            #expect(field.autocapitalizationType == (isAddress ? .none : plain.autocapitalizationType), "\(type)")
            #expect(field.autocorrectionType == (isAddress ? .no : plain.autocorrectionType), "\(type)")
            #expect(field.autofillType == nil, "\(type) alone offers nothing to fill in")
        }
        await page.close()
    }
    #endif

    @Test("A modifier of the page for the same thing wins, on the field and around it")
    func modifiers() async throws {
        #if os(macOS)
        let own = "textContentType(.username).autocorrectionDisabled(false)"
        let around = "textContentType(.nickname)"
        let old = "disableAutocorrection(false)"
        #else
        let own = "textContentType(.username).keyboardType(.numberPad).textInputAutocapitalization(.words).autocorrectionDisabled(false)"
        let around = "textContentType(.nickname).keyboardType(.phonePad)"
        let old = "autocapitalization(.allCharacters).disableAutocorrection(false)"
        #endif
        let page = try await AutofillPage("""
        <VStack>
            <TextField value="own" type="email" autocomplete="email" style="\(own)" />
            <VStack style="\(around)"><TextField value="around" type="url" autocomplete="url" /></VStack>
            <TextField value="old" type="url" style="\(old)" />
        </VStack>
        """)
        await page.expectTypes([("own", .username), ("around", .nickname), ("old", nil)])
        #if !os(macOS)
        let fields = try ["own", "around", "old"].map { try #require(page.field($0)) }
        #expect(fields.map(\.keyboardType) == [.numberPad, .phonePad, .URL])
        #expect(fields.map(\.autocapitalizationType) == [.words, .none, .allCharacters])
        #expect(fields.map { $0.autocorrectionType == .no } == [false, true, false])
        #endif
        await page.close()
    }

    @Test("What the app says for all its fields stays, and the attributes of a field count more")
    func modifiersOfApp() async throws {
        let body = """
        <VStack>
            <TextField value="plain" />
            <TextField value="mail" type="email" autocomplete="email" />
        </VStack>
        """
        let page = try await AutofillPage(body) { view in
            #if os(macOS)
            AnyView(view.textContentType(.nickname))
            #else
            AnyView(view.textContentType(.nickname).keyboardType(.asciiCapable).textInputAutocapitalization(.characters))
            #endif
        }
        await page.expectTypes([("plain", .nickname), ("mail", .emailAddress)])
        #if !os(macOS)
        let fields = try ["plain", "mail"].map { try #require(page.field($0)) }
        #expect(fields.map(\.keyboardType) == [.asciiCapable, .emailAddress])
        #expect(fields.map(\.autocapitalizationType) == [.allCharacters, .none])
        #endif
        await page.close()
    }

    @Test("A change of `autocomplete` or `type` by the page keeps the focus and the text")
    func change() async throws {
        let page = try await AutofillPage("<TextField id='field' value='' autocomplete='cc-type' />")
        let field = try #require(page.field(""))
        let node = try page.element("field")
        page.window.write("Ada", in: 0, andStay: true)
        #expect(field.autofillType == .creditCardType)

        // The system has nothing of the user for these, so it offers nothing while the field has the focus.
        let changes: [(String, String, FyreTextContentType?)] = [
            ("autocomplete", "cc-csc", .creditCardSecurityCode), ("autocomplete", "off", Self.nothing),
            ("autocomplete", "sex", nil), ("type", "tel", nil),
        ]
        for (name, value, type) in changes {
            page.set(name, value, of: node.id)
            #expect(await waitUntil { node.attributeValue(for: name) == value && field.autofillType == type }, "\(value)")
            #if os(iOS) || os(visionOS)
            #expect(field.isFirstResponder, "\(value)")
            #elseif os(macOS)
            #expect(field.currentEditor() != nil, "\(value)")
            #endif
            #expect(page.field("Ada") === field, "\(value)")
        }
        #if !os(macOS)
        #expect(await waitUntil { field.keyboardType == .phonePad })
        #endif
        await page.close()
    }

    #if os(iOS) || os(macOS) || os(visionOS)
    @Test("What a password manager fills in reaches the engine like any edit, and the other fields keep their text")
    func passwordManager() async throws {
        let page = try await AutofillPage("""
        <WebForm action="/send" method="post"><VStack>
            <TextField id="user" name="user" autocomplete="username" />
            <SecureField id="password" name="password" autocomplete="current-password" />
            <TextField id="note" name="note" value="Keep" />
            <Button id="send" type="submit">Send</Button>
        </VStack></WebForm>
        """)
        let user = try page.element("user").id, password = try page.element("password").id
        let fields = page.fields
        try #require(fields.count == 3)
        // The user types a password, then goes to the name.
        page.window.write("old", in: 1, andStay: true)
        #expect(await waitUntil { page.session.focusedTextControlID == password })
        page.focus(fields[0])
        #expect(await waitUntil { page.session.focusedTextControlID == user })

        // The system fills both fields, also the one that the user is not in, and says so.
        page.fill(fields[0], with: "ada")
        page.fill(fields[1], with: "secret")
        #expect(await waitUntil { page.heard.count == 6 }, "\(page.heard)")
        // As in a browser, the page hears `change` from both at once.
        #expect(page.heard == [
            .input(password, "old"), .change(password, "old"),
            .input(user, "ada"), .change(user, "ada"), .input(password, "secret"), .change(password, "secret"),
        ])
        #expect(page.fields.map(\.shownText) == ["ada", "secret", "Keep"])

        // Then the user goes to the password and types. That is no fill, so it has no `change` before the user presses the button.
        page.window.write("Other", in: 1, andStay: true)
        #expect(await waitUntil { page.heard.last == .input(password, "Other") }, "\(page.heard)")
        page.session.activate(try page.element("send").id)
        #expect(await waitUntil { page.sent != nil && page.heard.contains(.activate) })
        #expect(page.heard.suffix(3) == [.input(password, "Other"), .change(password, "Other"), .activate], "\(page.heard)")
        #expect(page.sent == "user=ada&password=Other&note=Keep")
        await page.close()
    }

    /// SwiftUI can say late that the user is in a field, and here nobody is in one at all.
    @Test("The page hears `change` before the button, also from fields that never had the focus")
    func fieldsWithoutFocus() async throws {
        let page = try await AutofillPage("""
        <WebForm action="/send" method="post"><VStack>
            <TextField id="user" name="user" autocomplete="username" />
            <SecureField id="password" name="password" autocomplete="current-password" />
            <Button id="send" type="submit">Send</Button>
        </VStack></WebForm>
        """)
        let user = try page.element("user").id, password = try page.element("password").id
        let fields = page.fields
        try #require(fields.count == 2)
        #expect(await waitUntil { page.session.focusedTextControlID == nil })
        page.fill(fields[0], with: "ada")
        page.fill(fields[1], with: "secret")
        #expect(await waitUntil { page.heard.contains(.input(password, "secret")) }, "\(page.heard)")
        page.session.activate(try page.element("send").id)
        #expect(await waitUntil { page.sent != nil })
        #expect(page.heard == [
            .input(user, "ada"), .change(user, "ada"), .input(password, "secret"), .change(password, "secret"), .activate,
        ], "\(page.heard)")
        #expect(page.sent == "user=ada&password=secret")
        await page.close()
    }
    #endif
}

/// What the engine has heard of the user.
private enum Heard: Equatable {
    /// A text while the user types, and the text that the user is done with.
    case input(FyreNodeID, String), change(FyreNodeID, String)
    case activate
}

/// A page in a window, and the fields of AppKit or UIKit in it.
@MainActor
private final class AutofillPage {
    private final class Server: Sendable {
        let heard = Mutex<[Heard]>([])
        let sent = Mutex<String?>(nil)
    }

    let session: FyreTabSession
    let window: HostedWindow<AnyView>
    private let host = LocalVMLMockHost()
    private let engine: FyreEngine
    private let server = Server()

    init(_ body: String, around: (FyreView) -> AnyView = { AnyView($0) }) async throws {
        host.registerRoute("/", vml: "<vml><body>\(body)</body></vml>")
        host.registerDynamicRoute("/send") { [server] request in
            let data = request.formData.map { "\($0.name)=\($0.value ?? "")" }.joined(separator: "&")
            server.sent.withLock { $0 = data }
            return .vml("<Text>Thanks</Text>")
        }
        host.onInput { [server] _, _, event in
            switch event {
            case .editControl(let nodeID, .text(let text, _, _), _, let isFinal, _):
                server.heard.withLock { $0.append(isFinal ? .change(nodeID, text) : .input(nodeID, text)) }
            case .activate:
                server.heard.withLock { $0.append(.activate) }
            default:
                break
            }
        }
        engine = FyreEngine(host: host)
        session = try await engine.openTab(url: URL(string: "https://fyre.local/"))
        window = HostedWindow(around(FyreView(session: session)), size: CGSize(width: 400, height: 600))
        #expect(await waitUntil { self.window.hasAppeared && self.session.hasRenderedBody })
        // Every test starts with a page whose fields SwiftUI has made.
        #expect(await waitUntil { !self.fields.isEmpty })
    }

    var heard: [Heard] { server.heard.withLock { $0 } }
    var sent: String? { server.sent.withLock { $0 } }

    /// The fields from top to bottom.
    var fields: [NativeField] {
        window.layout()
        #if os(macOS)
        let root: NSView = window.hosting
        let found = views(of: root).compactMap { $0 as? NSTextField }.filter(\.isEditable)
        #else
        let root: UIView = window.hosting.view
        let found = views(of: root).compactMap { $0 as? UITextField }
        #endif
        return found.sorted { $0.convert($0.bounds, to: root).minY < $1.convert($1.bounds, to: root).minY }
    }

    /// The field that shows `text`.
    func field(_ text: String) -> NativeField? { fields.first { $0.shownText == text } }

    func focus(_ field: NativeField) {
        #if os(macOS)
        window.window.makeFirstResponder(field)
        #else
        field.becomeFirstResponder()
        #endif
    }

    /// What AutoFill does with a field: it gives it a text, and the field says that it has changed.
    func fill(_ field: NativeField, with text: String) {
        #if os(macOS)
        // The field that the user is in has an editor, and there the text goes.
        if let editor = field.currentEditor() as? NSTextView {
            editor.insertText(text, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        } else {
            field.stringValue = text
            NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: field)
        }
        #else
        field.text = text
        field.sendActions(for: .editingChanged)
        #endif
    }

    /// Expects the field with each text to have its content type. SwiftUI may set it a moment after the field appears.
    func expectTypes(_ expected: [(String, FyreTextContentType?)], sourceLocation: SourceLocation = #_sourceLocation) async {
        _ = await waitUntil(timeout: .seconds(5)) {
            expected.allSatisfy { self.field($0.0).map(\.autofillType) == .some($0.1) }
        }
        for (text, type) in expected {
            #expect(field(text).map(\.autofillType) == .some(type), "\(text)", sourceLocation: sourceLocation)
        }
    }

    #if os(iOS) || os(visionOS)
    func editor(_ text: String) -> UITextView? {
        views(of: window.hosting.view).compactMap { $0 as? UITextView }.first { $0.text == text }
    }
    #endif

    func element(_ id: String) throws -> FyreNode { try #require(session.store.root?.descendant(withID: id)) }

    /// What a script does with `setAttribute`.
    func set(_ name: String, _ value: String, of id: FyreNodeID) {
        _ = host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: id, name: name, value: value)])
    }

    func close() async {
        window.close()
        await engine.shutdown()
    }

    #if os(macOS)
    private func views(of view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap { views(of: $0) }
    }
    #else
    private func views(of view: UIView) -> [UIView] {
        [view] + view.subviews.flatMap { views(of: $0) }
    }
    #endif
}

private extension NativeField {
    var shownText: String? {
        #if os(macOS)
        stringValue
        #else
        text
        #endif
    }

    var autofillType: FyreTextContentType? {
        #if os(macOS)
        contentType
        #else
        textContentType
        #endif
    }
}

#if os(iOS) || os(visionOS)
private extension UITextView {
    var autofillType: FyreTextContentType? { textContentType }
}
#endif
#endif
