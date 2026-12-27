import Foundation
import SwiftUI
import Testing
import FyreBridge
@testable import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

@MainActor
private final class LocaleRecorder {
    var values: [String: Locale] = [:]
}

private struct LocaleProbeView: View {
    let onRead: @MainActor (Locale) -> Void
    @Environment(\.locale) private var locale

    var body: some View {
        let _ = onRead(locale)
        SwiftUI.Color.clear.frame(width: 12, height: 12)
    }
}

@Suite("VML View & Environment Conformance Tests", .oneAtATime)
@MainActor
struct VMLViewAndEnvironmentTests {

    // MARK: - Helpers

    private func parseSingleRootElement(_ vml: String) throws -> FyreNode {
        var nextID: FyreNodeID = 1
        let subtree = try LocalVMLParser.parse(vml, manifest: .standard, startingNodeID: &nextID)
        let document = FyreNode(subtree: subtree)
        return try #require(document.children.first { $0.kind == .element })
    }

    private func parseEnvironmentModifier(_ style: String) throws -> EnvironmentModifier {
        let parser = ModifierParser(registry: .standard())
        let parsed = parser.parse(style)
        #expect(parsed.issues.isEmpty, "Expected no parse issues for '\(style)', got: \(parsed.issues)")
        let modifier = try #require(parsed.modifiers.first?.viewModifier?.modifier as? EnvironmentModifier)
        return modifier
    }

    private func parseEnvironmentCall(_ style: String) throws -> ModifierCall {
        let parsed = ModifierSyntaxParser.parseChains(from: style)
        return try #require(parsed.calls.first)
    }

    #if !os(tvOS)
    // MARK: - 2. The Range of a Slider (VML §10.2)

    /// The engine reads the range and warns about a wrong one. For a control, `0..<10` means the same as `0...10`.
    @Test("A slider has the range that the engine has read", arguments: [
        ("min='20' max='80'", 20...80), ("min='100' max='0'", 0...100), ("max='60'", 0...60),
        ("in='0...100'", 0...1), ("lowerBound='0' upperBound='100'", 0...1), ("", 0...1),
    ])
    func rangeOfSlider(attributes: String, range: ClosedRange<Double>) throws {
        let slider = try parseSingleRootElement("<Slider value='25' step='0.5' \(attributes) />")
        let bounds = Slider.resolveBounds(for: slider, session: nil)
        #expect(bounds == range)
        #expect(Slider.resolveCurrentValue(for: slider, in: bounds) == min(max(25, range.lowerBound), range.upperBound))
        #expect(Slider.resolveStep(for: slider, in: bounds, session: nil) == 0.5)
    }

    // MARK: - 3. The Range of a Gauge (VML §10.2)

    @Test("A gauge has the range between its bounds, and puts wrong ones in order")
    func rangeOfGauge() async throws {
        func bounds(_ attributes: String) throws -> ClosedRange<Double> {
            Gauge.resolveBounds(for: try parseSingleRootElement("<Gauge value='30' \(attributes)><Text>Temp</Text></Gauge>"), session: nil)
        }
        #expect(try bounds("min='20' max='40'") == 20...40)
        #expect(try bounds("max='50'") == 0...50)
        #expect(try bounds("lowerBound='0' upperBound='100'") == 0...1)

        var range: ClosedRange<Double>?
        let events = await captureDiagnostics { range = try? bounds("min='50' max='10'") }
        #expect(range == 10...50)
        #expect(events.contains { $0.code == "FYRE-ATTR-001" && $0.message.contains("Normalized inverted Gauge range") })

        let vml = """
        <VStack spacing="12">
            <Slider value="40" min="0" max="100"><Text>Progress</Text></Slider>
            <Slider value="4" min="0" max="10" step="1"><Text>Discrete</Text></Slider>
            <Gauge value="0.75" min="0" max="1"><Text>Unit Gauge</Text></Gauge>
            <Gauge value="25" min="10" max="50"><Text>Load</Text></Gauge>
        </VStack>
        """
        let root = try parseSingleRootElement(vml)
        let engine = FyreEngine(host: LocalVMLMockHost(), registry: .standard())
        let page = NodeView(node: root)
            .environment(engine)
            .environment(engine.modifierParser)
            .environment(\.fyreContext, FyreRenderContext(session: nil, engine: engine))
        await expectMatch(page, size: CGSize(width: 320, height: 240)) {
            SwiftUI.VStack(spacing: 12) {
                SwiftUI.Slider(value: .constant(40), in: 0...100) { SwiftUI.Text("Progress") }
                SwiftUI.Slider(value: .constant(4), in: 0...10, step: 1) { SwiftUI.Text("Discrete") }
                SwiftUI.Gauge(value: 0.75, in: 0...1) { SwiftUI.Text("Unit Gauge") }
                SwiftUI.Gauge(value: 25, in: 10...50) { SwiftUI.Text("Load") }
            }
        }
    }
    #endif

    // MARK: - 4. The Axes of a ScrollView (VML §13.1)

    @Test("A scroll view scrolls along the axes that the page names, and up and down without them")
    func axesOfScrollView() async throws {
        func axes(_ attributes: String) throws -> Axis.Set {
            ScrollView.resolveAxes(for: try parseSingleRootElement("<ScrollView \(attributes)><Text>A</Text></ScrollView>"), session: nil)
        }
        #expect(try axes("axes='horizontal'") == .horizontal)
        #expect(try axes("axes=' horizontal , vertical '") == [.horizontal, .vertical])
        #expect(try axes("axes='all'") == [.horizontal, .vertical])
        #expect(try axes("") == .vertical)

        let horizontal = try parseSingleRootElement(#"<ScrollView axes="horizontal"><HStack><Text>A</Text></HStack></ScrollView>"#)
        let engine = FyreEngine(host: LocalVMLMockHost(), registry: .standard())
        let page = NodeView(node: horizontal)
            .environment(engine)
            .environment(engine.modifierParser)
            .environment(\.fyreContext, FyreRenderContext(session: nil, engine: engine))
        await expectMatch(page, size: CGSize(width: 240, height: 120)) {
            SwiftUI.ScrollView(.horizontal) {
                SwiftUI.HStack {
                    SwiftUI.Text("A")
                }
            }
        }
    }

    // MARK: - 5. EnvironmentModifier `\.locale` (VML §13.2)

    @Test("EnvironmentModifier parses all valid \\.locale forms")
    func environmentModifierLocaleValidForms() throws {
        let cases: [(style: String, expected: Locale)] = [
            (#"environment(\.locale, Locale(identifier: "fr"))"#, Locale(identifier: "fr")),
            (#"environment(\.locale, Locale.init(identifier: "fr_FR"))"#, Locale(identifier: "fr_FR")),
            (#"environment(\.locale, SwiftUI.Locale(identifier: "pt-BR"))"#, Locale(identifier: "pt-BR")),
            (#"environment(\.locale, Foundation.Locale(identifier: "ko-KR"))"#, Locale(identifier: "ko-KR")),
            (#"environment(\.locale, Foundation.Locale.init(identifier: "nl-NL"))"#, Locale(identifier: "nl-NL")),
            (#"environment(\.locale, Locale("ja-JP"))"#, Locale(identifier: "ja-JP")),
            (#"environment(\.locale, .init(identifier: "es"))"#, Locale(identifier: "es")),
            (#"environment(\.locale, .init("it"))"#, Locale(identifier: "it")),
            (#"environment(\.locale, .current)"#, .current),
            (#"environment(\.locale, Locale.current)"#, .current),
            (#"environment(\.locale, Foundation.Locale.current)"#, .current),
            (#"environment(\.locale, .autoupdatingCurrent)"#, .autoupdatingCurrent),
            (#"environment(\.locale, Locale.autoupdatingCurrent)"#, .autoupdatingCurrent),
            (#"environment(\.locale, "de")"#, Locale(identifier: "de")),
            (#"environment(\EnvironmentValues.locale, Locale(identifier: "fr"))"#, Locale(identifier: "fr")),
        ]

        for entry in cases {
            let modifier = try parseEnvironmentModifier(entry.style)
            if case .locale(let parsed) = modifier {
                #expect(parsed == entry.expected, "Locale mismatch for '\(entry.style)'")
            } else {
                Issue.record("Expected .locale case for '\(entry.style)'")
            }
        }
    }

    @Test("EnvironmentModifier rejects empty locale identifiers and invalid types with ModifierParseError.invalidArgumentValue")
    func environmentModifierLocaleRejectsInvalidInputs() throws {
        let invalidStyles = [
            #"environment(\.locale, Locale(identifier: ""))"#,
            #"environment(\.locale, Locale(identifier: "   "))"#,
            #"environment(\.locale, Locale(""))"#,
            #"environment(\.locale, .init(identifier: ""))"#,
            #"environment(\.locale, "")"#,
            #"environment(\.locale, "  \t  ")"#,
            #"environment(\.locale, Locale())"#,
            #"environment(\.locale, Locale(region: "fr"))"#,
            #"environment(\.locale, Locale(identifier: "fr", extra: "en"))"#,
            #"environment(\.locale, Locale(identifier: .fr))"#,
            #"environment(\.locale, nil)"#,
            #"environment(\.locale, .dark)"#,
            #"environment(\.locale, Color.current)"#,
            #"environment(\.locale, Color("fr"))"#,
        ]

        let parser = ModifierParser(registry: .standard())
        for style in invalidStyles {
            let call = try parseEnvironmentCall(style)
            do {
                _ = try EnvironmentModifier(syntax: call)
                Issue.record("Expected EnvironmentModifier to reject '\(style)'")
            } catch let error as ModifierParseError {
                if case .invalidArgumentValue(let modifier, let argument, _) = error {
                    #expect(modifier == "EnvironmentModifier")
                    #expect(argument == "locale")
                } else {
                    Issue.record("Expected invalidArgumentValue for '\(style)', got: \(error)")
                }
            }

            let parsed = parser.parse(style)
            #expect(parsed.allAsViewModifiers.modifiers.isEmpty, "Expected no resolved view modifiers for '\(style)'")
            #expect(parsed.issues.contains { $0.code == "FYRE-MOD-002" }, "Expected FYRE-MOD-002 issue for '\(style)'")
        }
    }

    @Test("EnvironmentModifier propagates \\.locale into SwiftUI descendant views")
    func environmentModifierPropagatesLocaleToDescendants() async throws {
        let recorder = LocaleRecorder()
        let registry = FyreElementRegistry.standard()
        registry.registerView("LocaleProbe") { node in
            let probeID = node.attributeValue(for: "id") ?? ""
            return LocaleProbeView { locale in
                recorder.values[probeID] = locale
            }
        }

        let vml = """
        <VStack style='environment(\\.locale, Locale(identifier: "fr"))'>
            <LocaleProbe id="fr-probe" />
            <VStack style='environment(\\.locale, "ja-JP")'>
                <LocaleProbe id="ja-probe" />
            </VStack>
        </VStack>
        """
        let root = try parseSingleRootElement(vml)
        let engine = FyreEngine(host: LocalVMLMockHost(), registry: registry)
        let window = HostedWindow(
            NodeView(node: root)
                .environment(engine)
                .environment(engine.modifierParser)
                .environment(\.fyreContext, FyreRenderContext(session: nil, engine: engine)),
            size: CGSize(width: 200, height: 200)
        )
        defer { window.close() }
        let haveRead = await waitUntil { recorder.values.count == 2 }
        #expect(haveRead)
        #expect(recorder.values["fr-probe"]?.identifier == "fr")
        #expect(recorder.values["ja-probe"]?.identifier == "ja-JP")
    }
}
