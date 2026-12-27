import Foundation
import Synchronization
import Testing
import FyreBridge
import FyreCraneMock

/// What a page gets from its stylesheets: the modifiers, fonts and warnings that `LocalVMLMockHost` sends.
///
/// The rules themselves are the work of the engine, which has tests of its own in `crane-mock`.
@Suite("Stylesheets")
struct StylesheetTests {
    // MARK: - Selectors

    @Test(arguments: [
        ("HStack", ["starred", "plain"]),
        ("hstack", []),
        (".card", ["starred", "plain"]),
        (".Card", []),
        ("#save", ["save"]),
        ("[lang]", ["note"]),
        (#"[lang|="en"]"#, ["note"]),
        (#"[role="destructive"]"#, []),
        (#"[role="destructive" i]"#, ["delete"]),
        (#"[role$="IVE" s]"#, []),
        ("#page Image", ["star"]),
        ("#page > Image", []),
        (".card + Button", ["save"]),
        (".card ~ Button", ["save", "delete"]),
        (":is(.icon, #note)", ["star", "note"]),
        (".card:not(.muted)", ["starred"]),
        (":has(Image)", ["page", "starred"]),
        (":has(> Image)", ["starred"]),
        (".card:has(+ Button)", ["plain"]),
        (".card:has(~ Button)", ["starred", "plain"]),
        (":root > *", ["page"]),
        ("#page > :first-child", ["starred"]),
        ("#page > :last-child", ["delete"]),
        ("#page > :nth-child(odd)", ["starred", "save"]),
        ("#page > :nth-child(even)", ["plain", "delete"]),
        ("#page > :nth-child(2n+1)", ["starred", "save"]),
        ("#page > :nth-child(2 of .card)", ["plain"]),
        ("#page > :nth-last-child(2)", ["save"]),
        ("Text:only-child", ["note"]),
        ("Image:empty", ["star"]),
        ("Text:empty", []),
        ("HStack::slot(header)", ["title"]),
        ("Button:enabled", ["save"]),
        ("Button:disabled", ["delete"]),
    ] as [(String, Set<String>)])
    func selector(_ selector: String, selects ids: Set<String>) async throws {
        let page = try await StyledPage("""
        <VStack id="page">
            <HStack id="starred" class="card">
                <Image id="star" class="icon" systemName="star" />
                <Text id="title" template="header">Starred</Text>
            </HStack>
            <HStack id="plain" class="card muted"><Text id="note" lang="en-US">Plain</Text></HStack>
            <Button id="save">Save</Button>
            <Button id="delete" role="Destructive" disabled="true">Delete</Button>
        </VStack>
        """, vss: "\(selector) { bold(); }")
        #expect(Set(page.styles.filter { $0.value == ["bold()"] }.keys) == ids)
    }

    // MARK: - Cascade

    @Test("Modifiers come in order of layer, then specificity, then place in the sheet. The style attribute is last")
    func cascade() async throws {
        let page = try await StyledPage(#"<Button id="save" class="main" style="inline();">Save</Button>"#, vss: """
        @layer base, theme;
        #save { id(); }
        .main { class(); }
        Button { type(); }
        Button { typeAgain(); }
        :where(#save) { where(); }
        @layer { #save { unnamedLayer(); } }
        @layer theme { .main { theme(); } }
        @layer base {
            #save { base(); }
            @layer button { #save { baseButton(); } }
        }
        """)
        #expect(page.styles["save"] == [
            "baseButton()", "base()", "theme()", "unnamedLayer()",
            "where()", "type()", "typeAgain()", "class()", "id()", "inline()",
        ])
    }

    @Test func nesting() async throws {
        let page = try await StyledPage("""
        <VStack id="card" class="card wide">
            <Text id="title" class="title">Title</Text>
            <HStack><Text id="note" class="title">Note</Text></HStack>
        </VStack>
        """, vss: """
        .card {
            --edge: 12;
            tag([{key: "v"}]);
            Text { descendant(); }
            & > .title { child(); }
            &.wide { wide(); }
            @media (target: ios) { padding(var(--edge)); }
            @media (target: tvos) { padding(99); }
            @supports (element(VStack)) { opacity(1); }
        }
        """, capabilities: FyreDialectCapabilities(dialect: "swiftui", supportedElements: ["VStack"]))
        #expect(page.styles == [
            "card": [#"tag([{key: "v"}])"#, "padding(12)", "opacity(1)", "wide()"],
            "title": ["descendant()", "child()"],
            "note": ["descendant()"],
        ])
    }

    @Test("reset; drops the modifiers of lower layers, and keeps the variables")
    func reset() async throws {
        let page = try await StyledPage("""
        <VStack>
            <Button id="plain" class="plain" style="--accent: red; opacity(0.9);">Plain</Button>
            <Button id="inline" style="reset; bold();">Inline</Button>
        </VStack>
        """, vss: """
        @layer base, theme;
        @layer base { Button { --accent: blue; padding(12); } }
        @layer theme { .plain { reset; tint(var(--accent)); } }
        """)
        #expect(page.styles == ["plain": ["tint(red)", "opacity(0.9)"], "inline": ["bold()"]])
    }

    @Test("A page without a stylesheet can use variables and reset; in its style attributes")
    func styleAttributesAlone() async throws {
        let page = try await StyledPage("""
        <VStack id="parent" style="--pad: 14; padding(var(--pad));">
            <Text id="child" style="padding(4); reset; padding(var(--pad));">Child</Text>
        </VStack>
        """)
        #expect(page.styles == ["parent": ["padding(14)"], "child": ["padding(14)"]])
    }

    // MARK: - var() and attr()

    /// Without a result, only the modifier that asked for the variable is left out.
    @Test(arguments: [
        ("var(--pad)", "20"),
        ("var(--Pad)", "99"),
        ("var(--ofParent)", "8"),
        ("var(--ofClass)", "2"),
        ("var(--none, 5)", "5"),
        ("var(--none, var(--none, 6))", "6"),
        ("var(--none, var(--pad, 7))", "20"),
        ("var(--none)", nil),
        ("var(--loop, 5)", "5"),
        ("var(--loop)", nil),
    ] as [(String, String?)])
    func variable(_ expression: String, is value: String?) async throws {
        let page = try await StyledPage("""
        <VStack><VStack style="--ofParent: 8;"><Text id="text" class="small">Text</Text></VStack></VStack>
        """, vss: """
        :root { --pad: 20; --Pad: 99; --ofParent: 4; --loop: var(--back); --back: var(--loop); }
        Text { padding(\(expression)); bold(); --ofClass: 1; }
        .small { --ofClass: 2; }
        """)
        #expect(page.styles["text"] == (value.map { ["padding(\($0))"] } ?? []) + ["bold()"])
        #expect(page.warnings.isEmpty == (value != nil))
    }

    /// A value that is not of the type counts as missing.
    @Test(arguments: [
        ("<string>", #"Hi "Bob""#, #""Hi \"Bob\"""#),
        ("<number>", "-12.5", "-12.5"),
        ("<number>", "many", nil),
        ("<integer>", "42", "42"),
        ("<integer>", "-12.5", nil),
        ("<length>", "16px", "16"),
        ("<length>", "12bogus", nil),
        ("<angle>", "45deg", "45deg"),
        ("<angle>", "45", "45deg"),
        ("<angle>", "45px", nil),
        ("<angle>", ".degrees(45)", nil),
        ("<color>", "#2563eb", "#2563eb"),
        ("<color>", "teal", "teal"),
        ("<color>", ".blue", nil),
        ("<color>", ".blue.opacity(0.5)", nil),
        ("<color>", "notacolor", nil),
        ("<boolean>", "true", "true"),
        ("<boolean>", "0", "false"),
        ("<boolean>", "TRUE", nil),
        ("<boolean>", "maybe", nil),
        // A word stands for the value of SwiftUI with this name.
        ("<ident>", "headline", ".headline"),
        ("<ident>", ".headline", nil),
        ("<ident>", "two words", nil),
    ] as [(String, String, String?)])
    func attribute(ofType type: String, with value: String, is result: String?) async throws {
        let page = try await StyledPage("<Text id='text' data-value='\(value)'>Text</Text>", vss: """
        Text { m(attr(data-value type(\(type)))); m(attr(data-value type(\(type)), fallback)); }
        """)
        #expect(page.styles["text"] == (result.map { ["m(\($0))", "m(\($0))"] } ?? ["m(fallback)"]))
    }

    @Test("A type that does not exist leaves the modifier out, also with a fallback")
    func attributeOfUnknownType() async throws {
        let page = try await StyledPage(#"<Text id="text" data-value="https://example.com/a.png">Text</Text>"#, vss: """
        Text { m(attr(data-value type(<url>), fallback)); m(attr(data-value type(*), fallback)); bold(); }
        """)
        #expect(page.styles["text"] == ["bold()"])
        #expect(!page.warnings.isEmpty)
    }

    @Test func attributeWithoutType() async throws {
        let page = try await StyledPage(#"<Text id="text" dataValue="8">Text</Text>"#, vss: """
        :root { --none: 4; }
        Text { m(attr(dataValue)); m(attr(datavalue, 2)); m(attr(missing, var(--none))); m(attr(missing)); }
        """)
        #expect(page.styles["text"] == ["m(8)", "m(2)", "m(4)"])
    }

    // MARK: - @media

    @Test(arguments: [
        ("(prefers-color-scheme: dark)", true),
        ("(prefers-color-scheme: light)", false),
        ("(prefers-reduced-motion)", true),
        ("(prefers-reduced-motion: reduce)", true),
        ("(prefers-reduced-transparency: reduce)", true),
        ("(prefers-contrast: more)", true),
        ("(prefers-contrast: no-preference)", false),
        ("(color-gamut: srgb)", true),
        ("(color-gamut: p3)", true),
        ("(color-gamut: rec2020)", false),
        ("(target: visionos)", true),
        ("(target: ios)", false),
        ("(input: gaze)", true),
        ("(hover: hover) and (pointer: coarse)", true),
        ("(h-size: regular) and (v-size: compact)", true),
        ("(spatial)", true),
        ("(spatial: immersive)", true),
        ("(dir: rtl)", true),
        ("(os >= 26.0)", true),
        ("(os >= 26.2)", false),
        ("(18.0 <= os <= 26.1)", true),
        ("(orientation: landscape)", true),
        ("(orientation: portrait)", false),
        ("(min-width: 768px)", true),
        ("(max-width: 768px)", false),
        ("(600px <= width <= 1024px)", true),
        ("(600px <= width <= 800px)", false),
        ("(height = 600px)", true),
        ("(target: watchos), (target: visionos)", true),
        ("(target: ios) or (spatial: immersive)", true),
        ("(target: ios) and (spatial: immersive)", false),
        ("not (target: watchos)", true),
        ("screen and (dir: rtl)", true),
        ("print", false),
        ("not print", true),
    ] as [(String, Bool)])
    func mediaQuery(_ query: String, matches: Bool) async throws {
        let page = try await StyledPage(
            #"<Text id="text">Text</Text>"#,
            vss: "@media \(query) { Text { bold(); } }",
            profile: FyreClientProfile(
                target: .visionos,
                osVersion: "26.1",
                input: .gaze,
                spatial: .immersive,
                horizontalSizeClass: .regular,
                verticalSizeClass: .compact,
                displayGamut: .p3,
                colorScheme: .dark,
                contrast: .increased,
                reducedMotion: true,
                reducedTransparency: true,
                layoutDirection: .rtl
            ),
            viewport: FyreViewportMetrics(width: 900, height: 600)
        )
        #expect(page.styles["text"] == (matches ? ["bold()"] : []))
    }

    @Test(arguments: [
        (.macos, "(hover: hover) and (pointer: fine)"),
        (.tvos, "(hover: none) and (pointer: none)"),
        (.ios, "(hover: none) and (pointer: coarse)"),
        (.ios, "(prefers-color-scheme: light) and (prefers-reduced-motion: no-preference) and (spatial: none)"),
    ] as [(FyreTargetPlatform, String)])
    func mediaQueryMatchesDefaults(of target: FyreTargetPlatform, query: String) async throws {
        let page = try await StyledPage(
            #"<Text id="text">Text</Text>"#,
            vss: "@media \(query) { Text { bold(); } }",
            profile: FyreClientProfile(target: target, osVersion: "26.0")
        )
        #expect(page.styles["text"] == ["bold()"])
    }

    @Test("A change sends new styles, and only for the elements that look different now")
    func liveChanges() async throws {
        let page = try await StyledPage("""
        <VStack id="page">
            <VStack id="theme" />
            <VStack id="left" class="column" />
            <VStack id="right" class="column" />
            <Text id="badge" data-pad="6">New</Text>
            <Button id="button">Tap</Button>
            <TextField id="field" />
            <Text id="other">Other</Text>
        </VStack>
        """, vss: """
        :root { --surface: white; }
        @media (prefers-color-scheme: dark) { :root { --surface: black; } }
        #theme { background(var(--surface)); }
        .column { padding(8); }
        @media (width >= 768px) { .column { padding(24); } }
        #badge { padding(attr(data-pad type(<number>))); }
        #badge.new { bold(); }
        #button:hover { opacity(0.8); }
        #button:active { opacity(0.5); }
        #field:focus { border(.blue); }
        #page:focus-within { focusWithin(); }
        #other { italic(); }
        """, viewport: FyreViewportMetrics(width: 390, height: 844))

        let badge = try #require(page.nodeID(of: "badge"))
        let button = try #require(page.nodeID(of: "button"))
        let field = try #require(page.nodeID(of: "field"))

        let dark = FyreClientProfile(target: .ios, osVersion: "26.0", colorScheme: .dark)
        #expect(await page.newStyles { await $0.setClientProfile(dark, tabID: page.tabID) } == ["theme": ["background(black)"]])

        let wide = FyreViewportMetrics(width: 1024, height: 768)
        #expect(await page.newStyles { await $0.setViewport(tabID: page.tabID, metrics: wide) }
            == ["left": ["padding(8)", "padding(24)"], "right": ["padding(8)", "padding(24)"]])

        #expect(await page.newStyles {
            $0.emitOps(tabID: page.tabID, ops: [.setAttribute(nodeID: badge, name: "data-pad", value: "20")])
        } == ["badge": ["padding(20)"]])
        #expect(await page.newStyles {
            $0.emitOps(tabID: page.tabID, ops: [.setAttribute(nodeID: badge, name: "class", value: "new")])
        } == ["badge": ["padding(20)", "bold()"]])

        #expect(await page.newStyles {
            await $0.dispatchInput(tabID: page.tabID, event: .hover(nodeID: button, isHovering: true))
        } == ["button": ["opacity(0.8)"]])
        #expect(await page.newStyles {
            $0.emitOps(tabID: page.tabID, ops: [.setInteractionStates(nodeID: button, states: .active)])
        } == ["button": ["opacity(0.5)"]])
        #expect(await page.newStyles {
            await $0.dispatchInput(tabID: page.tabID, event: .focus(nodeID: field))
        } == ["field": ["border(.blue)"], "page": ["focusWithin()"]])
    }

    // MARK: - @supports

    @Test("@supports asks the client about a modifier once, and again when the client can do something else")
    func supports() async throws {
        let questions = Mutex<[String]>([])
        func capabilities(_ supported: String...) -> FyreDialectCapabilities {
            FyreDialectCapabilities(
                dialect: "swiftui",
                supportedElements: ["VStack"],
                supportedModifiers: ["padding"],
                supportsModifierSignature: { question in
                    questions.withLock { $0.append(question) }
                    return supported.contains(question)
                }
            )
        }
        let page = try await StyledPage(#"<VStack id="box" />"#, vss: """
        @supports (element(VStack)) { #box { element(); } }
        @supports (element(vstack)) { #box { wrongCase(); } }
        @supports (padding) { #box { name(); } }
        @supports (tabStyle(.sidebar)) { #box { sidebar(); } }
        @supports (tabStyle(  .sidebar  )) and (element(VStack)) { #box { and(); } }
        @supports (tabStyle(.page)) { #box { page(); } }
        @supports (tabStyle(.page)) or (padding) { #box { or(); } }
        @supports not (tabStyle(.page)) { #box { not(); } }
        @supports (what is this???) { #box { malformed(); } }
        @supports not (what is this???) { #box { notMalformed(); } }
        """, capabilities: capabilities("tabStyle(.sidebar)"))
        #expect(page.styles["box"] == ["element()", "name()", "sidebar()", "and()", "or()", "not()"])
        #expect(questions.withLock { $0 } == ["tabStyle(.sidebar)", "tabStyle(.page)"])

        await page.host.setClientProfile(FyreClientProfile(target: .ios, osVersion: "26.0", colorScheme: .dark), tabID: page.tabID)
        #expect(questions.withLock { $0.count } == 2)

        await page.host.setDialectCapabilities(capabilities("tabStyle(.page)"))
        #expect(page.styles["box"] == ["element()", "name()", "page()", "or()"])
        #expect(questions.withLock { $0.count } == 4)
    }

    // MARK: - @font-face

    @Test("A page declares each of its fonts once, and a font inside @media when the query matches")
    func fontFaces() async throws {
        let page = try await StyledPage("<Text>Text</Text>", vss: """
        @font-face {
            font-family: "Display";
            src: local("Display"), url("../fonts/Display.woff2") format("woff2"),
                 url("../fonts/Display.ttf") format("truetype");
            font-weight: 700;
            font-style: italic;
            font-display: block;
        }
        @font-face {
            font-family: "Mono";
            src: url(/fonts/Mono.otf);
            font-weight: 600 800;
            font-style: oblique 12deg;
            font-display: optional;
        }
        @media (prefers-color-scheme: dark) {
            @font-face { font-family: "Dark"; src: url("/fonts/Dark.ttc"); font-display: fallback; }
        }
        """)
        let display = FyreFontFaceDescriptor(
            family: "Display",
            sourceURL: URL(string: "https://example.com/fonts/Display.ttf"),
            weight: .bold,
            style: .italic,
            display: .block
        )
        let mono = FyreFontFaceDescriptor(
            family: "Mono",
            sourceURL: URL(string: "https://example.com/fonts/Mono.otf"),
            weight: .semibold,
            style: .oblique,
            display: .optional
        )
        let dark = FyreFontFaceDescriptor(
            family: "Dark",
            sourceURL: URL(string: "https://example.com/fonts/Dark.ttc"),
            display: .fallback
        )
        #expect(page.fontFaces.map(\.descriptor) == [display, mono])

        await page.host.setClientProfile(FyreClientProfile(target: .ios, osVersion: "26.0", colorScheme: .dark), tabID: page.tabID)
        #expect(page.fontFaces.map(\.descriptor) == [display, mono, dark])
    }

    // MARK: - @import and <link>

    @Test func imports() async throws {
        let page = try await StyledPage(#"<Text id="text">Text</Text>"#, vss: """
        @charset "utf-8";
        @layer base, theme;
        @import url("./base.vss") layer(base);
        @import "../shared/dark.vss" layer(theme.dark) supports(element(Text)) (prefers-color-scheme: dark);
        @import "/unsupported.vss" supports(element(Unknown));
        @layer theme { Text { theme(); } }
        @import "/late.vss";
        """, otherSheets: [
            "/styles/base.vss": ":root { --accent: red; } Text { base(); }",
            "/shared/dark.vss": "Text { tint(var(--accent)); }",
            "/unsupported.vss": "Text { unsupported(); }",
            "/late.vss": "Text { late(); }",
        ], capabilities: FyreDialectCapabilities(dialect: "swiftui", supportedElements: ["Text"]))
        #expect(page.styles["text"] == ["base()", "theme()"])
        #expect(page.warnings.contains { $0.contains("@import must precede") })

        await page.host.setClientProfile(FyreClientProfile(target: .ios, osVersion: "26.0", colorScheme: .dark), tabID: page.tabID)
        #expect(page.styles["text"] == ["base()", "tint(red)", "theme()"])
    }

    @Test("A page only uses stylesheets for its own dialect, and no alternate ones")
    func links() async throws {
        let page = try await StyledPage(#"<Text id="text">Text</Text>"#, head: """
        <link rel="stylesheet" type="text/jetpack+vss" href="/jetpack.vss" />
        <link rel="stylesheet" type="text/vss" href="/shared.vss" />
        <link rel="stylesheet" href="/untyped.vss" />
        <link rel="alternate stylesheet" href="/alternate.vss" />
        <link rel="manifest" href="/manifest.vss" />
        <style type="text/jetpack+vss">Text { jetpack(); }</style>
        <style type="text/swiftui+vss">Text { inPage(); }</style>
        """, otherSheets: [
            "/jetpack.vss": "Text { jetpack(); }",
            "/shared.vss": "Text { shared(); }",
            "/untyped.vss": "Text { untyped(); }",
            "/alternate.vss": "Text { alternate(); }",
            "/manifest.vss": "Text { manifest(); }",
        ])
        #expect(page.styles["text"] == ["shared()", "untyped()", "inPage()"])
    }

    @Test("Without one of its stylesheets, a page still gets the others, and warns")
    func missingStylesheets() async throws {
        let page = try await StyledPage("<Text>Text</Text>")
        page.host.registerStylesheet("/online.vss", vss: "Text { online(); }")
        page.host.registerOfflineCachedStylesheet("/cached.vss", vss: "Text { cached(); }")
        page.host.registerFailingStylesheet("/broken.vss", statusCode: 500, message: "Internal Server Error")
        page.host.registerOfflineCachedRoute("/other", vml: """
        <vml>
            <head>
                <link rel="stylesheet" href="/broken.vss" />
                <link rel="stylesheet" href="/cached.vss" />
                <link rel="stylesheet" href="/online.vss" />
            </head>
            <body><Text id="text" style="inline();">Text</Text></body>
        </vml>
        """)
        await page.host.navigate(tabID: page.tabID, url: try #require(URL(string: "https://example.com/other")))
        #expect(page.styles["text"] == ["cached()", "online()", "inline()"])
        #expect(page.warnings.contains { $0.contains("/broken.vss") && $0.contains("500") })

        page.host.setSimulatedOffline(true)
        await page.host.reload(tabID: page.tabID)
        #expect(page.styles["text"] == ["cached()", "inline()"])
        #expect(page.warnings.contains { $0.contains("/online.vss") })
    }

    // MARK: - Limits and mistakes

    struct Mistake: CustomTestStringConvertible {
        let testDescription: String
        let vss: String
        let warning: String

        init(_ name: String, _ vss: String, warning: String) {
            testDescription = name
            self.vss = vss
            self.warning = warning
        }
    }

    @Test("A mistake costs only what is wrong, and every other rule still counts", arguments: [
        Mistake("sheet too long", "Text { tooLong(); }" + String(repeating: " ", count: 512_000), warning: "512000"),
        Mistake("rules too deep", """
        Text { \(String(repeating: "& { ", count: 70)) tooDeep(); \(String(repeating: " }", count: 70)) }
        """, warning: "depth (64)"),
        Mistake("variables too deep", """
        :root { \((0..<35).map { "--v\($0): var(--v\($0 + 1));" }.joined()) --v35: 12; }
        Text { padding(var(--v0)); }
        """, warning: "depth"),
        Mistake("variables that double", """
        :root { --v0: "A"; \((1...16).map { "--v\($0): var(--v\($0 - 1)) var(--v\($0 - 1));" }.joined()) }
        Text { accessibilityLabel(var(--v16)); }
        """, warning: "4096"),
        Mistake("variable too long", """
        :root { --long: "\(String(repeating: "A", count: 5_000))"; }
        Text { accessibilityLabel(var(--long)); }
        """, warning: "4096"),
        Mistake("script as a sheet", #"@import "javascript:alert(1)";"#, warning: "@import"),
        Mistake("local file as a sheet", #"@import "file:///etc/passwd";"#, warning: "@import"),
        Mistake("script as a font", """
        @font-face { font-family: "Bad"; src: url("javascript:alert(1)"); }
        """, warning: "@font-face"),
        Mistake("local file as a font", """
        @font-face { font-family: "Bad"; src: url("file:///etc/passwd"); }
        """, warning: "@font-face"),
        Mistake("broken selector", "[lang { broken(); }", warning: "selector"),
        Mistake("broken modifier", "Text { padding((16); }", warning: "padding((16)"),
    ])
    func mistake(_ mistake: Mistake) async throws {
        let page = try await StyledPage(
            #"<Text id="text">Text</Text>"#,
            vss: mistake.vss,
            head: "<style>Text { other(); }</style>"
        )
        #expect(page.styles["text"] == ["other()"])
        #expect(page.fontFaces.isEmpty)
        #expect(page.warnings.contains { $0.contains(mistake.warning) }, "\(page.warnings)")
    }

    @Test("Stylesheets can import each other, but only 8 deep")
    func importLimits() async throws {
        let sheets = Dictionary(uniqueKeysWithValues: (1...9).map { depth in
            ("/\(depth).vss", "@import \"/\(depth + 1).vss\"; Text { sheet(\(depth)); }")
        })
        let deep = try await StyledPage(
            #"<Text id="text">Text</Text>"#, vss: #"@import "/1.vss";"#, otherSheets: sheets
        )
        #expect(deep.styles["text"] == (1...8).reversed().map { "sheet(\($0))" })
        #expect(deep.warnings.contains { $0.contains("maximum @import depth") })

        let circle = try await StyledPage(
            #"<Text id="text">Text</Text>"#,
            vss: #"@import "/other.vss"; Text { app(); }"#,
            otherSheets: ["/other.vss": #"@import "/styles/app.vss"; Text { other(); }"#]
        )
        #expect(circle.styles["text"] == ["other()", "app()"])
        #expect(circle.warnings.contains { $0.contains("cycle") })
    }
}

/// A page in a `LocalVMLMockHost`, and what the host sent for it.
private final class StyledPage: FyreHostDelegate, Sendable {
    private struct Received {
        var nodeIDs: [String: FyreNodeID] = [:]
        var styles: [String: [String]] = [:]
        var newStyles: [String: [String]] = [:]
        var fontFaces: [FyreFontFacePayload] = []
        var warnings: [String] = []
    }

    let host = LocalVMLMockHost()
    let tabID: FyreTabID
    private let received = Mutex(Received())

    /// Shows `body` with the stylesheet `vss`, which is at `/styles/app.vss`, and with what else is in `head`.
    init(
        _ body: String,
        vss: String? = nil,
        head: String = "",
        otherSheets: [String: String] = [:],
        profile: FyreClientProfile = FyreClientProfile(target: .ios, osVersion: "26.0"),
        viewport: FyreViewportMetrics? = nil,
        capabilities: FyreDialectCapabilities? = nil
    ) async throws {
        tabID = try await host.createTab(initialURL: nil, profile: profile, geometry: GeometrySnapshot())
        host.delegate = self
        if let viewport { await host.setViewport(tabID: tabID, metrics: viewport) }
        if let capabilities { await host.setDialectCapabilities(capabilities) }
        for (path, sheet) in otherSheets { host.registerStylesheet(path, vss: sheet) }
        if let vss { host.registerStylesheet("/styles/app.vss", vss: vss) }
        let link = vss == nil ? "" : #"<link rel="stylesheet" href="/styles/app.vss" />"#
        let commit = host.loadVML(
            "<vml><head>\(link)\(head)</head><body>\(body)</body></vml>",
            into: tabID,
            url: URL(string: "https://example.com/page")
        )
        try #require(commit != nil)
    }

    /// The modifiers of each element that has an id.
    var styles: [String: [String]] { received.withLock { $0.styles } }
    var fontFaces: [FyreFontFacePayload] { received.withLock { $0.fontFaces } }
    var warnings: [String] { received.withLock { $0.warnings } }

    func nodeID(of id: String) -> FyreNodeID? { received.withLock { $0.nodeIDs[id] } }

    /// The styles that the host sends during `change`.
    func newStyles(after change: (LocalVMLMockHost) async -> Void) async -> [String: [String]] {
        received.withLock { $0.newStyles = [:] }
        await change(host)
        return received.withLock { $0.newStyles }
    }

    func hostDidEmitCommit(_ commit: RenderCommit) {
        received.withLock { received in
            for op in commit.ops {
                switch op {
                case .resetDocument(let document):
                    received.nodeIDs = [:]
                    received.styles = [:]
                    var nodes = [document.root]
                    while let node = nodes.popLast() {
                        nodes += node.children
                        guard let id = node.attributes["id"] else { continue }
                        received.nodeIDs[id] = node.id
                        received.styles[id] = node.resolvedStyleStatements
                    }
                case .setInternedStyles(let nodeID, let indices):
                    let id = received.nodeIDs.first { $0.value == nodeID }?.key ?? "node \(nodeID)"
                    received.styles[id] = indices.map { commit.styleTable[$0] }
                    received.newStyles[id] = received.styles[id]
                default:
                    break
                }
            }
        }
    }

    func hostDidDeclareFontFace(_ payload: FyreFontFacePayload) {
        received.withLock { $0.fontFaces.append(payload) }
    }

    func hostDidEmitConsole(tabID: FyreTabID, level: FyreConsoleLevel, message: String) {
        guard level == .warning else { return }
        received.withLock { $0.warnings.append(message) }
    }

    func hostDidEmitNavigation(_ event: FyreNavigationEvent) {}
    func hostDidRequestDialog(_ request: FyreDialogRequest) {}
    func hostDidFailNavigation(tabID: FyreTabID, url: URL, errorDescription: String) {}
}
