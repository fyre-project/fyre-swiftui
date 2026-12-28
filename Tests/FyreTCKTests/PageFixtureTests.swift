import Foundation
import SwiftUI
import Testing
import FyreBridge
@testable import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

extension FyreTCKTests {
    // MARK: - Addresses

    @Test("The client allows and refuses the addresses that the kit names")
    @MainActor
    func addresses() throws {
        let fixture = try Fixture(contentsOf: Self.fixtures("security/url_and_injection.json"))
        let cases = try fixture.objects("address_cases")
        #expect(cases.count == 190)
        let wrong = try cases.filter { testCase in
            let expected = try testCase.object("expected")
            let resolved = try Self.followedAddress(in: testCase)?.absoluteString
            return try resolved != (expected.bool("allowed") ? expected.get("resolved", as: [String].self).last : nil)
        }.map { try $0.string("id") }
        #expect(wrong == [])
    }

    /// Where the client ends after all redirects, or `nil` if it refuses one of the addresses.
    @MainActor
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
            let sites = try testCase.strings("sites")
            let engine = FyreEngine(host: ProgrammaticMockHost())
            engine.additionalSites = Set(sites)
            let rules = FyreDeepLinkConfiguration(
                customSchemeToOrigin: ["exampleapp": try #require(sites.first.flatMap(URL.init(string:)))]
            )
            return URL(string: address).flatMap { rules.resolve($0, engine: engine) }
        }
        let page = try testCase.optional("page", as: String.self).flatMap(URL.init(string:))
        return try testCase.strings("redirects").reduce(
            FyreNode.sanitizedURL(from: address, relativeTo: page, context: context)
        ) { previous, redirect in
            previous.flatMap { FyreNode.sanitizedURL(from: redirect, relativeTo: $0, context: context) }
        }
    }

    // MARK: - Names of Events

    @Test("A style cannot send the events that the kit names")
    @MainActor
    func eventNames() throws {
        let fixture = try Fixture(contentsOf: Self.fixtures("events/style_event_names.json"))
        let parser = ModifierParser(registry: .standard())
        let refusedNames = try fixture.strings("refused_names") + fixture.strings("refused_prefixes").map { "\($0)End" }
        var cases = refusedNames.map { (style: "onTapGesture(perform: \"\($0)\")", isRefused: true) }
        cases += try fixture.objects("cases").map {
            ("onTapGesture(perform: \"\(try $0.string("name"))\")", try $0.bool("refused"))
        }
        cases += try fixture.objects("modifier_cases").map { (try $0.string("style"), try $0.bool("refused")) }
        for (style, isRefused) in cases {
            #expect(parser.parse(style).issues.contains { $0.code == "FYRE-MOD-002" } == isRefused, "\(style)")
        }
    }

    // MARK: - Attributes and Documents

    @Test("The client reads the values of boolean attributes as the kit does")
    @MainActor
    func booleanAttributes() async throws {
        let cases = try Fixture(contentsOf: Self.fixtures("vml/boolean_attributes.json")).objects("cases")
        #expect(cases.count == 85)
        for testCase in cases {
            let name = try testCase.string("attribute")
            let value = try testCase.optional("value", as: String.self)
            var actual: Bool?
            FyreDiagnostics.resetDeduplication()
            let events = try await captureDiagnostics {
                let node = FyreNode(id: 1, kind: .element, tagName: "VStack", attributes: value.map { [name: $0] } ?? [:])
                actual = try testCase.string("kind") == "presence"
                    ? node.presenceBool(for: name)
                    : node.explicitBool(for: name) ?? testCase.bool("default")
            }
            #expect(try actual == testCase.bool("expected"), "\(name): \(value ?? "missing")")
            let code = try testCase.optional("diagnostic", as: String.self)
            #expect(events.map(\.code) == (code.map { [$0] } ?? []), "\(name): \(value ?? "missing")")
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

    @Test("A page shows what is in its <body>, with the styles of the <body>")
    @MainActor
    func pageBody() async throws {
        let cases = try Fixture(contentsOf: Self.fixtures("vml/page_body.json")).objects("cases")
        #expect(cases.count == 6)
        for testCase in cases {
            let id = try testCase.string("id")
            let expected = try testCase.object("expected")
            let registry = FyreElementRegistry.standard()
            let engine = FyreEngine(host: ProgrammaticMockHost(), registry: registry)
            let session = try await engine.openTab()
            session.receiveCommit(RenderCommit(tabID: session.id, sequence: 1, ops: [
                .resetDocument(root: try testCase.object("root").node()),
            ]))
            session.receiveCommit(RenderCommit(
                tabID: session.id, sequence: 2, ops: try testCase.objects("ops").map { try $0.renderOp() }
            ))

            #expect(session.hasRenderedBody, "\(id)")
            let body = try #require(session.store.root, "\(id)")
            let shown = body.children.filter { $0.kind != .comment }.map(\.tagName)
            #expect(try shown == expected.strings("shown"), "\(id)")
            #expect(try body.resolvedStyleStatements ?? [] == expected.strings("styles_of_the_page"), "\(id)")
            guard case .rendered = registry.renderViewResult(for: body) else {
                Issue.record("\(id) is not shown")
                continue
            }
            #expect(session.debugDiagnostics.isEmpty, "\(id)")
            await engine.shutdown()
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
        #expect(cases.count == 42)
        for testCase in cases {
            for part in testCase.has("subcases") ? try testCase.objects("subcases") : [testCase] {
                try await checkStyles(part, id: "\(testCase.string("id")) \(part.fields["name"] ?? "")")
            }
        }
    }

    @Test("An address in a style is the one that the kit expects, whichever stylesheet it stands in")
    @MainActor
    func addresses() async throws {
        let fixture = try Fixture(contentsOf: Self.fixtures("vss/addresses.json"))
        let cases = try fixture.objects("cases")
        #expect(cases.count == 26)
        for testCase in cases {
            let host = LocalVMLMockHost()
            try await host.start()
            for (address, vss) in try testCase.get("stylesheets", as: [String: String].self) { host.registerStylesheet(address, vss: vss) }
            let tabID = try await host.createTab(initialURL: nil, profile: nil, geometry: GeometrySnapshot())
            host.loadVML(try testCase.string("vml"), into: tabID, url: try fixture.url("url"))
            var nodes = [try #require(host.currentRoot(for: tabID))]
            while let node = nodes.last, node.attributes["id"] != "text" { nodes = nodes.dropLast() + node.children }
            let (id, statement) = (try testCase.string("id"), try testCase.object("expected").string("statement"))
            #expect(nodes.last?.resolvedStyleStatements == [statement], "\(id)")
            await host.shutdown()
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
            manifest: FyreDialectManifest(
                elements: testCase.has("elements") ? testCase.objects("elements").map { try $0.elementDefinition() } : [],
                attributeReferences: testCase.optional("attribute_references") ?? []
            )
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
            let names = rest.map { (type(of: $0.modifier) as? any RuntimeViewModifier.Type)?.baseName }
            #expect(names == styles.suffix(names.count).map { String($0.prefix { $0 != "(" }) }, "\(id) #\(element)")
        }
        func modifier(of element: String) -> (any ViewModifier)? {
            parser.parse(statements: page.styles[element] ?? []).modifiers.first?.viewModifier?.modifier
        }
        for (element, text) in try expected.optional("text_arguments_by_id", as: [String: String].self) ?? [:] {
            guard case .navigationTitleWithSwiftUICoreText(SwiftUI.Text(text)) = modifier(of: element) as? NavigationTitleModifier else {
                Issue.record("\(id) #\(element): \(String(describing: modifier(of: element)))")
                continue
            }
        }
        for (element, value) in try expected.optional("boolean_arguments_by_id", as: [String: Bool].self) ?? [:] {
            guard case .disabled(value) = modifier(of: element) as? DisabledModifier else {
                Issue.record("\(id) #\(element): \(String(describing: modifier(of: element)))")
                continue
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
        manifest: FyreDialectManifest = FyreDialectManifest()
    ) async throws -> StyledPage {
        let host = LocalVMLMockHost()
        try await host.start()
        if let capabilities { await host.setDialectCapabilities(capabilities) }
        try await host.registerDialectManifest(manifest)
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
