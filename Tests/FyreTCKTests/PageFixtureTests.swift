import Foundation
import SwiftUI
import Testing
@testable import FyreBridge
@testable import FyreSwiftUI
import FyreTestSupport

extension FyreTCKTests {
    // MARK: - Addresses

    @Test("The client allows and refuses the addresses that the kit names")
    func addresses() throws {
        let fixture = try Fixture(contentsOf: Self.fixtures("security/url_and_injection.json"))
        let cases = try fixture.objects("address_cases")
        #expect(cases.count == 185)
        let wrong = try cases.filter { testCase in
            let expected = try testCase.object("expected")
            let resolved = try Self.followedAddress(in: testCase)?.absoluteString
            return try resolved != (expected.bool("allowed") ? expected.get("resolved", as: [String].self).last : nil)
        }.map { try $0.string("id") }
        withKnownIssue("An address with http counts like one with https (#36)") {
            #expect(wrong.isEmpty)
        }
        #expect(wrong.allSatisfy { $0.contains("http") }, "\(wrong)")

        let extensions = try fixture.object("font_extension_allowlist")
        for name in try extensions.strings("allowed") { #expect(FyreNode.isAllowedFontExtension(name), "\(name)") }
        for name in try extensions.strings("denied") { #expect(!FyreNode.isAllowedFontExtension(name), "\(name)") }
    }

    /// Where the client ends after all redirects, or `nil` if it refuses one of the addresses.
    private static func followedAddress(in testCase: Fixture) throws -> URL? {
        let address = try testCase.string("address")
        let context: FyreNode.FyreURLContext
        switch try testCase.string("used_for") {
        case "navigation_link": context = .navigation
        case "link": context = .link
        case "share_link": context = .share
        case "image": context = .image
        case "font": context = .font
        case let other:
            #expect(other == "deep_link")
            let sites = try testCase.strings("sites").compactMap(URL.init(string:))
            let rules = FyreDeepLinkConfiguration(
                allowedHosts: Set(sites.compactMap { $0.host() }),
                customSchemeToOrigin: ["exampleapp": try #require(sites.first)]
            )
            return URL(string: address).flatMap(rules.resolve)
        }
        let page = try testCase.optional("page", as: String.self).flatMap(URL.init(string:))
        return try testCase.strings("redirects").reduce(
            FyreNode.sanitizedURL(from: address, relativeTo: page, context: context)
        ) { previous, redirect in
            previous.flatMap { FyreNode.sanitizedURL(from: redirect, relativeTo: $0, context: context) }
        }
    }

    @Test("The client knows the own sites of an app, and reports what it does not open")
    @MainActor
    func ownSites() async throws {
        let fixture = try Fixture(contentsOf: Self.fixtures("navigation/own_sites.json"))
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab()

        let origins = try fixture.objects("origins")
        #expect(origins.count == 13)
        let wrongOrigins = try origins.filter { try engine.isOwnSite($0.string("address")) != $0.has("origin") }.map(\.fields)
        withKnownIssue("An app cannot name its own sites (#22)") {
            #expect(wrongOrigins.isEmpty)
        }

        // Without a message from the engine, the address stays in the tab, or a link of the client opens it.
        let cases = try fixture.objects("cases")
        #expect(cases.count == 35)
        for testCase in cases {
            let expected = try testCase.object("expected")
            guard expected.has("engine_sends") else { continue }
            let id = try testCase.string("id")
            let request = try expected.object("engine_sends").openURLRequest(tabID: session.id)
            session.clearDiagnostics()
            session.receiveOpenURL(request)
            let codes = session.debugDiagnostics.map(\.code)
            withKnownIssue("Nothing opens outside of a tab (#22)") {
                #expect(try codes == (expected.optional("diagnostic").map { [$0] } ?? []), "\(id)")
                let result = try expected.string("result")
                if result != "nothing" { Issue.record("\(id): \(result) for \(request.url)") }
            }
        }
        await engine.shutdown()
    }

    // MARK: - Names of Events

    @Test("A style cannot send the events that the kit names")
    @MainActor
    func eventNames() throws {
        let fixture = try Fixture(contentsOf: Self.fixtures("events/style_event_names.json"))
        let parser = ModifierParser(registry: .standard())
        for testCase in try fixture.objects("cases") {
            let name = try testCase.string("name")
            let parsed = parser.parse("onTapGesture(perform: \"\(name)\")")
            let isRefused = parsed.issues.contains { $0.code == "FYRE-MOD-002" }
            #expect(isRefused == (try testCase.bool("refused")), "\(name)")
        }
    }

    // MARK: - Attributes and Documents

    @Test("The client reads the values of boolean attributes as the kit does")
    @MainActor
    func booleanAttributes() throws {
        let cases = try Fixture(contentsOf: Self.fixtures("vml/boolean_attributes.json")).objects("cases")
        #expect(cases.count == 85)
        let wrong = try cases.filter { testCase in
            let name = try testCase.string("attribute")
            let value = try testCase.optional("value", as: String.self)
            let node = FyreNode(id: 1, kind: .element, tagName: "VStack", attributes: value.map { [name: $0] } ?? [:])
            return try node.boolAttribute(name) != testCase.bool("expected")
        }.map(\.fields)
        withKnownIssue("Every value but false counts as true (#34)") {
            #expect(wrong.isEmpty)
        }
    }

    @Test("The parser takes the content of <style> and <script> as it is")
    func rawText() throws {
        let cases = try Fixture(contentsOf: Self.fixtures("vml/raw_text.json")).objects("cases")
        #expect(cases.count == 15)
        for testCase in cases {
            let id = try testCase.string("id")
            let expected = try testCase.object("expected")
            var nextID: FyreNodeID = 1
            guard expected.has("head") else {
                #expect(throws: LocalVMLParseError.self, "\(id)") {
                    try LocalVMLParser.parse(testCase.string("vml"), startingNodeID: &nextID)
                }
                continue
            }
            let document = try LocalVMLParser.parse(testCase.string("vml"), startingNodeID: &nextID)
            let vml = try #require(document.children.first)
            let head = try #require(vml.children.first { $0.tagName == "head" }, "\(id)")
            let body = try #require(vml.children.first { $0.tagName == "body" }, "\(id)")
            let elements = head.children.filter { $0.kind == .element }
            #expect(try elements.map(\.tagName) == expected.objects("head").map { try $0.string("tag_name") }, "\(id)")
            #expect(try elements.map(\.text) == expected.objects("head").map { try $0.string("text") }, "\(id)")
            #expect(body.children.map(\.tagName) == ["Text"], "\(id)")
            #expect(body.children.map(\.text) == ["After"], "\(id)")
        }
    }

    // MARK: - Styles

    @Test("The media queries of a page follow the profile of its window")
    func mediaFeatures() async throws {
        let fixture = try Fixture(contentsOf: Self.fixtures("vss/media_features.json"))
        let cases = Dictionary(grouping: try fixture.objects("cases"), by: { $0.fields["device"] as? String })
        for (name, cases) in cases {
            let device = try fixture.object("devices").object(try #require(name))
            let parameters = try device.object("profile").get("target", as: String.self)
            // This client runs on the devices of Apple only.
            guard FyreTargetPlatform(rawValue: parameters) != nil else { continue }
            let window = try device.object("window")
            let queries = try cases.map { try $0.string("query") }
            let styles = try await Self.styles(
                "<VStack>" + queries.indices.map { "<Text id=\"q\($0)\">A</Text>" }.joined() + "</VStack>",
                vss: queries.enumerated().map { "@media \($1) { #q\($0) { bold(); } }" }.joined(separator: "\n"),
                profile: FyreAcceptHeader.hydrateProfile(
                    from: try device.get("profile", as: [String: String].self),
                    fallback: .currentSystemDefault()
                ),
                viewport: FyreViewportMetrics(width: try window.double("width"), height: try window.double("height"))
            ).styles
            for (index, testCase) in cases.enumerated() {
                #expect(
                    (styles["q\(index)"] == ["bold()"]) == (try testCase.bool("matches")),
                    "\(name ?? ""): \(queries[index])"
                )
            }
        }
    }

    @Test("The styles that the client gets and applies are the ones that the kit expects")
    @MainActor
    func styles() async throws {
        let cases = try Fixture(contentsOf: Self.fixtures("vss/vss_conformance.json")).objects("cases")
        #expect(cases.count == 23)
        for testCase in cases {
            for part in testCase.has("subcases") ? try testCase.objects("subcases") : [testCase] {
                try await checkStyles(part, id: "\(testCase.string("id")) \(part.fields["name"] ?? "")")
            }
        }
    }

    @MainActor
    private func checkStyles(_ testCase: Fixture, id: String) async throws {
        var capabilities: FyreDialectCapabilities?
        if testCase.has("capabilities") {
            let fixture = try testCase.object("capabilities")
            let answers = try fixture.get("probe_responses", as: [String: Bool].self)
            capabilities = FyreDialectCapabilities(
                supportedElements: Set(try fixture.strings("supported_elements")),
                supportedModifiers: Set(try fixture.strings("supported_modifiers")),
                supportsModifierSignature: { answers[$0] ?? false }
            )
        }
        let page = try await Self.styles(
            testCase.string("vml"),
            vss: testCase.optional("vss"),
            capabilities: capabilities,
            attributeReferences: testCase.optional("attribute_references") ?? []
        )
        let expected = try testCase.object("expected")
        for (element, styles) in try expected.get("resolved_styles_by_id", as: [String: [String]].self) {
            #expect(page.styles[element] == styles, "\(id) #\(element)")
        }
        if let elements = try expected.optional("body_elements_present", as: [String].self) {
            #expect(page.elements.isSuperset(of: elements), "\(id)")
        }

        // What the client makes of the statements.
        let parser = ModifierParser(registry: .standard())
        for (element, styles) in try expected.optional("applied_styles_by_id", as: [String: [String]].self) ?? [:] {
            let parsed = parser.parse(statements: page.styles[element] ?? [])
            let rest: [AnyRuntimeViewModifier]
            switch page.tagNames[element] {
            case "Text": rest = parsed.applyToText(SwiftUI.Text("A")).viewModifiers.modifiers
            case "Image": rest = parsed.applyToImage(SwiftUI.Image(systemName: "star")).viewModifiers.modifiers
            // A shape comes back as a finished view, which does not tell.
            case "Circle": continue
            default: rest = parsed.allAsViewModifiers.modifiers
            }
            let names = rest.map { type(of: $0.modifier).baseName }
            #expect(names == styles.suffix(names.count).map { String($0.prefix { $0 != "(" }) }, "\(id) #\(element)")
        }
        for arguments in ["text_arguments_by_id", "boolean_arguments_by_id"] where expected.has(arguments) {
            for element in try expected.object(arguments).fields.keys.sorted() {
                let parsed = parser.parse(statements: page.styles[element] ?? [])
                let isNumber = page.styles[element]?.first?.contains(/\d/) == true || element == "word"
                withKnownIssue("A number is neither a text nor true or false (#32)") {
                    #expect(!parsed.hasIssues, "\(id) #\(element)")
                } when: {
                    isNumber
                }
            }
        }
    }

    /// What a page looks like to the client: the elements in its `<body>`, and the statements of those with an ID.
    private struct StyledPage {
        var styles: [String: [String]] = [:]
        var tagNames: [String: String] = [:]
        var elements: Set<String> = []
    }

    private static func styles(
        _ vml: String,
        vss: String?,
        profile: FyreClientProfile? = nil,
        viewport: FyreViewportMetrics? = nil,
        capabilities: FyreDialectCapabilities? = nil,
        attributeReferences: [String] = []
    ) async throws -> StyledPage {
        let host = LocalVMLMockHost()
        try await host.start()
        if let capabilities { await host.setDialectCapabilities(capabilities) }
        try await host.registerDialectManifest(FyreDialectManifest(attributeReferences: attributeReferences))
        if let vss { host.registerStylesheet("/styles/app.vss", vss: vss) }

        let link = #"<link rel="stylesheet" type="text/swiftui+vss" href="/styles/app.vss"/>"#
        let page = if vss == nil || vml.contains("/styles/app.vss") {
            vml
        } else if vml.contains("</head>") {
            vml.replacing("</head>", with: link + "</head>")
        } else {
            "<vml><head>\(link)</head><body>\(vml)</body></vml>"
        }

        let tabID = try await host.createTab(initialURL: nil, profile: profile, geometry: GeometrySnapshot())
        if let viewport { await host.setViewport(tabID: tabID, metrics: viewport) }
        host.loadVML(page, into: tabID, url: URL(string: "https://tck.fyre.local/vss"))

        var result = StyledPage()
        var nodes = [try #require(host.currentRoot(for: tabID))]
        while let node = nodes.popLast() {
            nodes += node.children
            result.elements.insert(node.tagName)
            guard let id = node.attributes["id"] else { continue }
            result.styles[id] = node.resolvedStyleStatements ?? []
            result.tagNames[id] = node.tagName
        }
        await host.shutdown()
        return result
    }
}

private extension FyreSubtreeNode {
    /// The text in this element.
    var text: String { children.map(\.textValue).joined() }
}
