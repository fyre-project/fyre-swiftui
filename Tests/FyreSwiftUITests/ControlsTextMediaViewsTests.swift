import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

@Suite("Controls, Text, Media & Shapes Views Tests", .oneAtATime)
@MainActor
struct ControlsTextMediaViewsTests {

    // MARK: - Helpers

    // MARK: - 2. FyreNumberParsing

    @Test("FyreNumberParsing rejects hex floats, NaN, Infinity, and emits FYRE-ATTR-001 via diagnostic overloads")
    func numberParsingValidationAndDiagnostics() async {
        #expect(FyreNumberParsing.parseDouble("42.5") == 42.5)
        #expect(FyreNumberParsing.parseDouble(" -12.25 ") == -12.25)
        #expect(FyreNumberParsing.parseDouble("1e3") == 1000.0)

        // Reject hex floats and non-finite numbers.
        #expect(FyreNumberParsing.parseDouble("0x10") == nil)
        #expect(FyreNumberParsing.parseDouble("0X1p4") == nil)
        #expect(FyreNumberParsing.parseDouble("+0x1.fp2") == nil)
        #expect(FyreNumberParsing.parseDouble("-0x10p0") == nil)
        #expect(FyreNumberParsing.parseDouble("NaN") == nil)
        #expect(FyreNumberParsing.parseDouble("inf") == nil)
        #expect(FyreNumberParsing.parseDouble("-infinity") == nil)
        #expect(FyreNumberParsing.parseNonNegativeCGFloat("-1") == nil)
        #expect(FyreNumberParsing.parseNonNegativeCGFloat("0x10") == nil)

        let node = FyreNode(
            id: 90_101,
            kind: .element,
            tagName: "Slider",
            attributes: [
                "value": "NaN",
                "hex": "0x1p4",
                "neg": "-8",
            ]
        )
        let events = await captureDiagnostics {
            #expect(FyreNumberParsing.parseFiniteDouble(node: node, attribute: "value", session: nil) == nil)
            #expect(FyreNumberParsing.parseFiniteDouble(node: node, attribute: "hex", session: nil) == nil)
            #expect(FyreNumberParsing.parseNonNegativeCGFloat(node: node, attribute: "neg", session: nil, clampNegativeToZero: true) == 0)
        }
        let attrEvents = events.filter { $0.code == "FYRE-ATTR-001" }
        #expect(attrEvents.count == 3)
    }

    // MARK: - 3. FyreCSSColor & ColorView

    @Test("FyreCSSColor and SwiftUI.Color reject malformed hex literals (#-f-f-f, #0x1234, #   f00) and invalid CSS strings")
    func cssColorRejectsMalformedHexAndRGB() {
        let invalidHexes = ["#-f-f-f", "#0x1234", "#   f00", "#+ff0000", "#12345", "#gggggg", "#"]
        for bad in invalidHexes {
            #expect(SwiftUI.Color(fromCSSHex: bad) == nil, "Expected Color(fromCSSHex: \(bad)) to be nil")
            #expect(SwiftUI.Color(fromNamedOrCSSHex: bad) == nil, "Expected Color(fromNamedOrCSSHex: \(bad)) to be nil")
            #expect(FyreCSSColor.parseRGBA(from: bad) == nil, "Expected FyreCSSColor.parseRGBA(\(bad)) to be nil")
        }

        let invalidRGBs = ["rgb(255, 0, 0 / 0.5)", "RGB(255, 0)", "rgba(0xFF, 0, 0, 1)", "rgb(255, 0, 0"]
        for bad in invalidRGBs {
            #expect(SwiftUI.Color(fromCSSRGB: bad) == nil, "Expected Color(fromCSSRGB: \(bad)) to be nil")
            #expect(SwiftUI.Color(fromNamedOrCSSHex: bad) == nil, "Expected Color(fromNamedOrCSSHex: \(bad)) to be nil")
            #expect(FyreCSSColor.parseRGBA(from: bad) == nil, "Expected FyreCSSColor.parseRGBA(\(bad)) to be nil")
        }
    }

    @Test("SwiftUI.Color and FyreCSSColor support case-insensitive RGB/RGBA, slash syntax, whitespace before %, named colors, and HSB decoding")
    func cssColorValidFormatsAndOpacityClamping() throws {
        let env = EnvironmentValues()

        let rawRgbUpper = SwiftUI.Color(fromNamedOrCSSHex: "RGB(255, 0, 128)")
        let rgbUpper = try #require(rawRgbUpper)
        let resolvedUpper = rgbUpper.resolve(in: env)
        #expect(abs(resolvedUpper.red - 1.0) < 0.01)
        #expect(abs(resolvedUpper.green - 0.0) < 0.01)
        #expect(abs(resolvedUpper.blue - (128.0 / 255.0)) < 0.02)
        #expect(abs(resolvedUpper.opacity - 1.0) < 0.01)

        let rawRgbSlashPercent = SwiftUI.Color(fromCSSRGB: "RGBA(100 % 50 % 0 % / 50 %)")
        let rgbSlashPercent = try #require(rawRgbSlashPercent)
        let resolvedSlash = rgbSlashPercent.resolve(in: env)
        #expect(abs(resolvedSlash.red - 1.0) < 0.01)
        #expect(abs(resolvedSlash.green - 0.5) < 0.02)
        #expect(abs(resolvedSlash.blue - 0.0) < 0.01)
        #expect(abs(resolvedSlash.opacity - 0.5) < 0.02)

        // Lowercased named color lookup.
        #expect(SwiftUI.Color(fromNamedOrCSSHex: "BLUE") == .blue)
        #expect(SwiftUI.Color(fromNamedOrCSSHex: "AccentColor") == .accentColor)

        // ParseStrategy trimming & dot-prefix stripping.
        #expect(try RGBColorSpaceParseStrategy().parse(" .displayP3 ") == .displayP3)
        #expect(try ButtonRoleParseStrategy().parse(" .destructive ") == .destructive)
        #expect(try RoundedCornerStyleParseStrategy().parse(" .continuous ") == .continuous)
        #expect(try AxisParseStrategy().parse(" .vertical ") == .vertical)
        #expect(try DateStyleParseStrategy().parse(" .relative ") == .relative)
    }

    // MARK: - 4. FyreTextDraftState

    @Test("Only a new text in a control that is not disabled is an edit")
    func textDraftStateTellsEdits() {
        let state = FyreTextDraftState()
        #expect(state.applyLocalEdit("page", authoritative: "page", isDisabled: false) == false)
        #expect(state.applyLocalEdit("typed", authoritative: "page", isDisabled: true) == false)
        #expect(state.displayedText(authoritative: "page") == "page")

        #expect(state.applyLocalEdit("typed", authoritative: "page", isDisabled: false) == true)
        #expect(state.applyLocalEdit("typed", authoritative: "page", isDisabled: false) == false)
        #expect(state.displayedText(authoritative: "page") == "typed")

        state.syncFromAuthoritative("page")
        #expect(state.displayedText(authoritative: "page") == "page")
    }

    @Test("A control with an empty control state does not fall back to its attributes")
    func emptyControlStateIsNotReplaced() async throws {
        let tabs = FyreNode(
            id: 90_101, kind: .element, tagName: "TabView",
            attributes: ["selection": "second"], controlState: .selection(values: [])
        )
        #expect(FyreSwiftUI.TabView.authoritativeSelection(for: tabs) == nil)

        #if os(macOS)
        let page = FyreNode(id: 90_102, kind: .element, tagName: "VStack", children: [
            FyreNode(
                id: 90_103, kind: .element, tagName: "ColorPicker",
                attributes: ["value": "#ff0000"], controlState: .color(cssValue: "")
            ),
            FyreNode(
                id: 90_104, kind: .element, tagName: "DatePicker",
                attributes: ["value": "2001-01-01T00:00:00Z"], controlState: .date(iso8601: "")
            ),
        ])
        let engine = FyreEngine(host: LocalVMLMockHost(), registry: .standard())
        let window = HostedWindow(
            VStack(node: page)
                .environment(engine)
                .environment(engine.modifierParser)
                .environment(\.fyreContext, FyreRenderContext(session: nil, engine: engine)),
            size: CGSize(width: 300, height: 200)
        )
        defer { window.close() }
        func control<Control: NSView>(_ type: Control.Type) -> Control? {
            var views: [NSView] = [window.hosting]
            while let view = views.popLast() {
                if let control = view as? Control { return control }
                views += view.subviews
            }
            return nil
        }
        #expect(await waitUntil { control(NSColorWell.self) != nil && control(NSDatePicker.self) != nil })
        #expect(control(NSColorWell.self)?.color.usingColorSpace(.sRGB)?.redComponent == 0)
        #expect(control(NSDatePicker.self).map { $0.dateValue.timeIntervalSinceNow > -600 } == true)
        #endif
    }

    // MARK: - 5. TextView Inline Link & Comment Normalization

    @Test("TextView inline <Link> preserves parentheses in URLs, avoids Markdown injection, and keeps inline spacing")
    func textViewInlineLinkAvoidsMarkdownInjection() throws {
        let labelText = FyreNode(id: 90_202, kind: .text, textValue: " Swift [v6]* _raw_ ")
        let linkNode = FyreNode(
            id: 90_201,
            kind: .element,
            tagName: "Link",
            attributes: [
                "destination": "https://en.wikipedia.org/wiki/Swift_(programming_language)",
            ],
            children: [labelText]
        )

        let attributed = TextView.inlineLinkAttributedString(for: linkNode, baseURL: nil)
        #expect(String(attributed.characters) == " Swift [v6]* _raw_ ")
        let expectedURL = try #require(URL(string: "https://en.wikipedia.org/wiki/Swift_(programming_language)"))
        #expect(attributed.runs.first?.link == expectedURL)

        // Relative inline link resolves against base URL.
        let relativeLink = FyreNode(
            id: 90_203,
            kind: .element,
            tagName: "Link",
            attributes: ["href": "/docs/api(v2)"],
            children: [FyreNode(id: 90_204, kind: .text, textValue: "API")]
        )
        let base = try #require(URL(string: "https://fyre.local/guide/intro"))
        let relAttributed = TextView.inlineLinkAttributedString(for: relativeLink, baseURL: base)
        #expect(relAttributed.runs.first?.link?.absoluteString == "https://fyre.local/docs/api(v2)")
    }

    // MARK: - 6. ShapeView

    #if !os(watchOS)
    @Test("A <Text> with a time interval counts to its end and stops there, as Text(timerInterval:) does")
    func textOfTimerInterval() async throws {
        let start = try Date("2000-01-01T12:00:00Z", strategy: .iso8601)
        let range = start...(start + 2 * 60 * 60)
        let attributes = #"timerInterval:start="2000-01-01T12:00:00Z" timerInterval:end="2000-01-01T14:00:00Z""#
        // Each has ended, or is paused, so that it does not change while it is drawn.
        try await expectMatch("""
            <VStack>
                <Text \(attributes)/>
                <Text timerIntervalStart="2000-01-01T12:00:00Z" timerIntervalEnd="2000-01-01T14:00:00Z" countsDown="false"/>
                <Text \(attributes) countsDown="false" showsHours="false"/>
                <Text \(attributes) pauseTime="2000-01-01T12:01:00Z"/>
            </VStack>
            """) {
            SwiftUI.VStack {
                SwiftUI.Text(timerInterval: range)
                SwiftUI.Text(timerInterval: range, countsDown: false)
                SwiftUI.Text(timerInterval: range, countsDown: false, showsHours: false)
                SwiftUI.Text(timerInterval: range, pauseTime: start + 60)
            }
        }
        // An interval that ends before it starts is turned around, with a warning. The drawing would show that.
        let inverted = FyreNode(id: 1, kind: .element, tagName: "Text", attributes: [
            "timerInterval:start": "2000-01-01T14:00:00Z", "timerInterval:end": "2000-01-01T12:00:00Z",
        ])
        #expect(inverted.timerInterval(in: .gmt, session: nil) == range)
    }
    #endif

    @Test("ShapeView parseCornerSize rejects booleans, clamps negative values with diagnostics, and ignores style modifier chain for cornerStyle")
    func shapeViewCornerSizeAndStyleNoCollision() async {
        // Reject CFBoolean in JSON cornerSize.
        #expect(SwiftUI.RoundedRectangle.parseCornerSize(#"{"width": true, "height": 12}"#) == nil)
        #expect(SwiftUI.RoundedRectangle.parseCornerSize(#"{"width": 12, "height": false}"#) == nil)
        #expect(SwiftUI.RoundedRectangle.parseCornerSize(#"{"width": 8, "height": 16}"#) == CGSize(width: 8, height: 16))
        #expect(SwiftUI.RoundedRectangle.parseCornerSize("10, 20") == CGSize(width: 10, height: 20))

        // Style modifier attribute must NOT be parsed as cornerStyle; negative cornerWidth clamps to 0 instead of falling back.
        let rectNode = FyreNode(
            id: 90_301,
            kind: .element,
            tagName: "RoundedRectangle",
            attributes: [
                "cornerRadius": "14",
                "cornerWidth": "-6",
                "style": "fill(.blue).frame(width: 40, height: 40)",
            ]
        )
        let events = await captureDiagnostics {
            let rect = SwiftUI.RoundedRectangle(fyreNode: rectNode)
            #expect(rect.cornerSize.width == 0)
            #expect(rect.cornerSize.height == 14)
            #expect(rect.style == .continuous)
        }
        #expect(events.contains { $0.code == "FYRE-ATTR-001" && $0.message.contains("cornerWidth") })

        let capsuleNode = FyreNode(
            id: 90_302,
            kind: .element,
            tagName: "Capsule",
            attributes: [
                "cornerStyle": " .continuous ",
                "style": "fill(.mint)",
            ]
        )
        let capsule = SwiftUI.Capsule(fyreNode: capsuleNode)
        #expect(capsule.style == .continuous)
    }

    // MARK: - 7. Slider, Stepper, Toggle, DatePicker, MultiDatePicker, Picker, ShareLink, AsyncImage, ImageView

    #if !os(tvOS)
    @Test("A slider makes room for an empty range, drops a step that does not fit, and keeps both in an edit")
    func sliderAndStepperEdgeCases() async {
        let badSlider = FyreNode(
            id: 90_402,
            kind: .element,
            tagName: "Slider",
            controlState: .numeric(value: 50, min: 50, max: 50, step: 200)
        )
        let sliderEvents = await captureDiagnostics {
            let bounds = Slider.resolveBounds(for: badSlider, session: nil)
            #expect(bounds == 50.0...51.0)
            #expect(Slider.resolveStep(for: badSlider, in: bounds, session: nil) == nil)
            #expect(Slider.resolveCurrentValue(for: badSlider, in: bounds) == 50.0)
        }
        #expect(sliderEvents.map(\.code) == ["FYRE-ATTR-001", "FYRE-ATTR-001"])

        // An edit keeps the range and the step.
        let stateSlider = FyreNode(
            id: 90_404,
            kind: .element,
            tagName: "Slider",
            controlState: .numeric(value: 10, min: 0, max: 50, step: 2)
        )
        #expect(Slider.updatedControlState(for: stateSlider, value: 12) == .numeric(value: 12, min: 0, max: 50, step: 2))
        #expect(Stepper.updatedControlState(for: stateSlider, value: 12) == .numeric(value: 12, min: 0, max: 50, step: 2))
    }
    #endif

    @Test("AsyncImage resolves relative url/src and classifies empty vs invalid URLs cleanly")
    func asyncImageURLResolution() throws {
        let baseURL = try #require(URL(string: "https://fyre.local/gallery/index"))

        let relativeNode = FyreNode(
            id: 90_601,
            kind: .element,
            tagName: "AsyncImage",
            attributes: ["url": "", "src": "/images/banner.png"]
        )
        #expect(AsyncImage.resolveURL(for: relativeNode, baseURL: baseURL) == .valid(try #require(URL(string: "https://fyre.local/images/banner.png"))))

        let emptyNode = FyreNode(
            id: 90_602,
            kind: .element,
            tagName: "AsyncImage",
            attributes: ["url": "   "]
        )
        #expect(AsyncImage.resolveURL(for: emptyNode, baseURL: baseURL) == .empty)

        let invalidNode = FyreNode(
            id: 90_603,
            kind: .element,
            tagName: "AsyncImage",
            attributes: ["url": "http://[invalid host"]
        )
        #expect(AsyncImage.resolveURL(for: invalidNode, baseURL: baseURL) == .invalid(raw: "http://[invalid host"))

        let dataURL = try #require(URL(string: "data:image/png;base64,iVBORw0KGgo="))
        let dataNode = FyreNode(
            id: 90_604,
            kind: .element,
            tagName: "AsyncImage",
            attributes: ["src": dataURL.absoluteString, "html": "data:text/html;base64,PGI+"]
        )
        #expect(AsyncImage.resolveURL(for: dataNode, baseURL: baseURL) == .valid(dataURL))
        #expect(dataNode.safeURL(for: "src", context: .image) == dataURL)
        #expect(dataNode.safeURL(for: "html", context: .image) == nil)
        #expect(dataNode.safeURL(for: "src", context: .link) == nil)
    }

    #if !os(visionOS)
    // A Vision Pro has a scene like this at once, and never shows it.
    @Test("<RealityView> shows its phase.empty until the scene is there", .enabled(if: canDrawScenes))
    func realityViewPlaceholder() async throws {
        var events: [String] = []
        let registry = FyreElementRegistry.standard()
        registry.registerView("Loading") { _ in
            SwiftUI.Text("Loading")
                .onAppear { events.append("shown") }
                .onDisappear { events.append("gone") }
        }
        let engine = FyreEngine(host: ProgrammaticMockHost(), registry: registry)
        let scene = FyreNode(id: 1, kind: .element, tagName: "RealityView", children: [
            FyreNode(id: 2, kind: .element, tagName: "Loading", attributes: ["template": "phase.empty"]),
            FyreNode(id: 3, kind: .element, tagName: "Box"),
        ])
        let session = FyreTabSession(id: 1, engine: engine)
        let window = HostedWindow(
            NodeView(node: scene).fyreSessionEnvironment(session), size: CGSize(width: 100, height: 100)
        )
        defer { window.close() }
        #expect(await waitUntil { events == ["shown", "gone"] })

        let element = registry.makeDialectManifest().elements.first { $0.tagName == "RealityView" }
        #expect(element?.templateSlots == ["phase.empty"])
    }
    #endif

    @Test("Picker recursively unwraps untagged Group and preserves Section structure")
    func pickerRecursiveGroupUnwrappingAndSections() {
        let optA = FyreNode(id: 90_701, kind: .element, tagName: "Text", attributes: ["tag": "a"])
        let optB = FyreNode(id: 90_702, kind: .element, tagName: "Text", attributes: ["tag": "b"])
        let innerGroup = FyreNode(id: 90_703, kind: .element, tagName: "Group", children: [optA])
        let outerGroup = FyreNode(id: 90_704, kind: .element, tagName: "Group", children: [innerGroup])
        let header = FyreNode(id: 90_705, kind: .element, tagName: "Text", attributes: ["template": "header"])
        let section = FyreNode(id: 90_706, kind: .element, tagName: "Section", children: [header, optB])

        let items = Picker.collectItems(from: [outerGroup, section])
        #expect(items.count == 2)

        if case let .option(_, node) = items[0] {
            #expect(node.id == optA.id)
        } else {
            Issue.record("Expected first item to be unwrapped option A")
        }

        if case let .section(_, _, options, headers, _) = items[1] {
            #expect(options.map(\.id) == [optB.id])
            #expect(headers.map(\.id) == [header.id])
        } else {
            Issue.record("Expected second item to be preserved Section")
        }
    }

    #if !os(tvOS)
    @Test("ShareLink handles uppercase URL schemes and subset preview matching with extra unused previews")
    func shareLinkUppercaseSchemeAndSubsetPreviews() {
        #expect(ShareLink.shareURL(from: "HTTPS://fyre.dev/docs", page: nil)?.absoluteString == "https://fyre.dev/docs")
        #expect(ShareLink.shareURL(from: "HTTP://", page: nil) == nil)

        let previewImage = FyreNode(
            id: 90_801,
            kind: .element,
            tagName: "Image",
            attributes: ["template": "image", "systemName": "star.fill"]
        )
        let usedPreview = FyreNode(
            id: 90_802,
            kind: .element,
            tagName: "SharePreview",
            attributes: ["item": "https://fyre.dev", "title": "Fyre"],
            children: [previewImage]
        )
        // Extra unused preview with no image should NOT strip image from the referenced item.
        let unusedPreview = FyreNode(
            id: 90_803,
            kind: .element,
            tagName: "SharePreview",
            attributes: ["item": "https://unused.example", "title": "Unused"]
        )
        let shareNode = FyreNode(
            id: 90_804,
            kind: .element,
            tagName: "ShareLink",
            attributes: ["item": "https://fyre.dev"],
            children: [usedPreview, unusedPreview]
        )

        let branch = ShareLink.resolvePreviews(for: ["https://fyre.dev"], in: shareNode)
        if case .imageOnly = branch {
            // Expected!
        } else {
            Issue.record("Expected .imageOnly preview branch when referenced item has image")
        }
    }
    #endif

    @Test("ImageView resolvedLabel skips comment and whitespace-only text children")
    func imageViewResolvedLabelSkipsCommentsAndWhitespace() {
        let comment = FyreNode(id: 90_901, kind: .comment, textValue: "ignored comment")
        let whitespace = FyreNode(id: 90_902, kind: .text, textValue: "   \n  ")
        let label = FyreNode(id: 90_903, kind: .text, textValue: "Accessibility Title")
        let imageNode = FyreNode(
            id: 90_904,
            kind: .element,
            tagName: "Image",
            attributes: ["name": "hero"],
            children: [comment, whitespace, label]
        )

        #expect(ImageView(node: imageNode).resolvedLabel(using: nil) != nil)
    }

    private func june(_ day: Int) -> Date {
        Date(timeIntervalSince1970: 1_780_272_000 + Double(day - 1) * 86_400)
    }

    @Test("Interactive controls and media views render safely including adversarial and disabled states")
    func viewsRenderSafely() async {
        let registry = FyreElementRegistry.standard()
        let host = ProgrammaticMockHost()
        let engine = FyreEngine(host: host, registry: registry)

        let root = FyreNode(
            id: 91_000,
            kind: .element,
            tagName: "VStack",
            children: [
                FyreNode(id: 91_001, kind: .element, tagName: "Button", attributes: ["disabled": "true"], children: [
                    FyreNode(id: 91_002, kind: .element, tagName: "Text", attributes: ["verbatim": "Disabled Button"])
                ]),
                FyreNode(id: 91_004, kind: .element, tagName: "Link", attributes: ["destination": ""], children: [
                    FyreNode(id: 91_005, kind: .element, tagName: "Text", attributes: ["verbatim": "Broken Link"])
                ]),
                FyreNode(id: 91_006, kind: .element, tagName: "AsyncImage", attributes: [
                    "url": "http://[invalid",
                    "style": "resizable().frame(width: 60, height: 40).clipShape(.rect(cornerRadius: 8))",
                ]),
                FyreNode(id: 91_007, kind: .element, tagName: "Gauge", attributes: ["value": "NaN", "min": "50"]),
                FyreNode(id: 91_008, kind: .element, tagName: "ProgressView", attributes: [
                    "timerInterval:start": "2026-06-10T00:00:00Z",
                    "timerInterval:end": "2026-06-01T00:00:00Z",
                ]),
                FyreNode(id: 91_009, kind: .element, tagName: "NamespaceContext", attributes: ["id": ""], children: [
                    FyreNode(id: 91_010, kind: .element, tagName: "Color", attributes: ["name": "RGB(10, 20, 30)", "opacity": "2.0"])
                ]),
                FyreNode(id: 91_011, kind: .element, tagName: "ContentUnavailableView", attributes: ["image": "", "description": ""], children: [
                    FyreNode(id: 91_012, kind: .element, tagName: "Text", attributes: ["verbatim": "Nothing here"])
                ]),
                FyreNode(id: 91_013, kind: .element, tagName: "Label", attributes: ["systemImage": ""], children: [
                    FyreNode(id: 91_014, kind: .element, tagName: "Text", attributes: ["verbatim": "Plain Label"])
                ]),
            ]
        )

        var events: [FyreDiagnosticEvent] = []
        let token = FyreDiagnostics.addObserver { events.append($0) }
        defer { FyreDiagnostics.removeObserver(token) }

        let page = VStack(node: root)
            .environment(engine)
            .environment(engine.modifierParser)
            .environment(\.fyreContext, FyreRenderContext(session: nil, engine: engine))
        await expectMatch(page, size: CGSize(width: 400, height: 600)) {
            SwiftUI.VStack {
                SwiftUI.Button("Disabled Button") {}.disabled(true)
                SwiftUI.Link("Broken Link", destination: URL(string: "about:blank")!)
                SwiftUI.Text(URLError(.badURL).localizedDescription)
                    .frame(width: 60, height: 40)
                    .clipShape(.rect(cornerRadius: 8))
                #if !os(tvOS)
                SwiftUI.Gauge(value: 50, in: 50...51) { EmptyView() }
                #endif
                SwiftUI.ProgressView(timerInterval: june(1)...june(10))
                SwiftUI.Color(.sRGB, red: 10 / 255, green: 20 / 255, blue: 30 / 255)
                SwiftUI.ContentUnavailableView {
                    SwiftUI.Text("Nothing here")
                }
                SwiftUI.Label {
                    SwiftUI.Text("Plain Label")
                } icon: {
                    EmptyView()
                }
            }
        }
        let hasReported = await waitUntil { events.contains { $0.code == "FYRE-ATTR-001" } }
        #expect(hasReported)
    }
}

#if !os(visionOS)
/// A Mac of GitHub is a virtual machine. With macOS 15, RealityKit sometimes ends the process there when it draws a scene.
private let canDrawScenes: Bool = {
    #if os(macOS)
    if #unavailable(macOS 26) {
        var isVirtual: Int32 = 0
        var size = MemoryLayout<Int32>.size
        sysctlbyname("kern.hv_vmm_present", &isVirtual, &size, nil, 0)
        return isVirtual == 0
    }
    #endif
    return true
}()
#endif
