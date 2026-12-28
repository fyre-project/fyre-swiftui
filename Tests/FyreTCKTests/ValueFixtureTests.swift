import SwiftUI
import Synchronization
import Testing
import FyreBridge
@testable import FyreCraneMock
@testable import FyreSwiftUI
import FyreTestSupport

extension FyreTCKTests {
    // MARK: - Values of Controls

    @Test("A control has the value that the kit expects, and the author hears of a wrong one")
    @MainActor
    func controlValues() async throws {
        let fixture = try Fixture(contentsOf: Self.fixtures("vml/control_values.json"))
        let page = try await ControlPage(
            elements: fixture.objects("elements").map { try $0.elementDefinition() },
            timeZone: fixture.object("profile").string("tz"),
            now: Date(fixture.string("now"), strategy: .iso8601)
        )
        let cases = try fixture.objects("cases")
        #expect(cases.count == 152)
        for testCase in cases {
            let vml = try testCase.string("vml")
            page.load(vml)
            try await page.check(testCase.object("expected"), place: "\(vml)")
        }
        let scenarios = try fixture.objects("scenarios")
        #expect(scenarios.count == 18)
        for scenario in scenarios {
            for (index, step) in try scenario.objects("steps").enumerated() {
                try await page.run(step)
                try await page.check(step.object("expected"), place: "\(scenario.string("id")), step \(index + 1)")
            }
        }
        await page.close()
    }

    @Test("The manifest says of each element what the kit expects, so a form sends what a browser sends")
    @MainActor
    func elementsInForms() throws {
        let elements = try Fixture(contentsOf: Self.fixtures("forms/data.json")).objects("elements").map {
            try $0.elementDefinition()
        }
        let manifest = FyreElementRegistry.standard().makeDialectManifest()
        #expect(manifest.fileModifiers == (try Fixture(contentsOf: Self.fixtures("forms/files.json")).strings("file_modifiers")))
        let known = Dictionary(uniqueKeysWithValues: manifest.elements.map { ($0.tagName, $0) })
        // A Mac has no `<MultiDatePicker>`.
        #expect(elements.map(\.tagName).filter { known[$0] == nil } == ["MultiDatePicker"])
        for element in elements {
            guard let actual = known[element.tagName] else { continue }
            let name: Comment = "\(element.tagName)"
            #expect(actual.formRole == element.formRole, name)
            #expect(actual.formRoleAttributes == element.formRoleAttributes, name)
            guard element.formRole == .control else { continue }
            #expect(actual.controlStateSchema == element.controlStateSchema, name)
            #expect(actual.valueAttributes == element.valueAttributes, name)
            #expect(actual.presenceAttributes == element.presenceAttributes, name)
            #expect(actual.defaultValue == element.defaultValue, name)
            #expect(actual.valueIsSecret == element.valueIsSecret, name)
            #expect(actual.minAttributes == element.minAttributes, name)
            #expect(actual.maxAttributes == element.maxAttributes, name)
            #expect(actual.stepAttributes == element.stepAttributes, name)
            #expect(actual.defaultMin == element.defaultMin && actual.defaultMax == element.defaultMax, name)
            // `multiple` means the same for every control, also without the manifest. Only a watch has a picker with seconds.
            let missing = Set(element.stateAttributes).subtracting(actual.stateAttributes).filter {
                $0.state != .multiple && $0.value != "hourMinuteAndSecond"
            }
            #expect(missing.isEmpty, name)
        }
    }
}

/// A page with one control. The test is the page, its scripts and the user.
@MainActor
private final class ControlPage {
    private let host = LocalVMLMockHost()
    private let engine: FyreEngine
    private let session: FyreTabSession
    private let heard = Heard()

    /// What the page has heard about its control since the last step.
    private final class Heard: Sendable {
        let events = Mutex<[String]>([])
    }

    init(elements: [FyreElementDefinitionSpec], timeZone: String, now: Date) async throws {
        let registry = FyreElementRegistry()
        for element in elements {
            let descriptor = FyreElementDescriptor(
                formRole: element.formRole,
                formRoleAttributes: element.formRoleAttributes,
                controlStateSchema: element.controlStateSchema,
                valueAttributes: element.valueAttributes,
                presenceAttributes: element.presenceAttributes,
                defaultValue: element.defaultValue,
                valueIsSecret: element.valueIsSecret,
                minAttributes: element.minAttributes,
                maxAttributes: element.maxAttributes,
                stepAttributes: element.stepAttributes,
                defaultMin: element.defaultMin,
                defaultMax: element.defaultMax,
                stateAttributes: element.stateAttributes
            )
            registry.registerView(element.tagName, descriptor: descriptor) { _ in SwiftUI.EmptyView() }
        }
        host.setTime(now)
        host.onPageEvent { [heard] _, name in
            if ["input", "change"].contains(name) { heard.events.withLock { $0.append(name) } }
            return false
        }
        engine = FyreEngine(host: host, registry: registry)
        engine.setClientProfile(FyreClientProfile(target: .macos, osVersion: "26.0", timeZone: timeZone))
        engine.additionalSites = ["https://app.example"]
        session = try await engine.openTab()
    }

    func close() async { await engine.shutdown() }

    func load(_ vml: String) {
        host.loadVML(vml, into: session.id, url: URL(string: "https://app.example/"))
    }

    func run(_ step: Fixture) async throws {
        if step.has("loads") { return try load(step.string("loads")) }
        if step.has("reloads") { return await host.reload(tabID: session.id) }
        if step.has("asks_for_a_copy") { return await host.requestResync(tabID: session.id) }
        if step.has("comes_back_later") {
            load("<Text/>")
            // Now it builds the page again.
            engine.handleMemoryPressure(.critical)
            await engine.maintenanceTask?.value
            return await host.goBack(tabID: session.id)
        }

        let control = try #require(control)
        if step.has("user_changes") {
            let edits = control.acknowledgedEditRevision
            try session.editControl(control.id, state: step.object("user_changes").controlState())
            #expect(await waitUntil { control.acknowledgedEditRevision > edits })
        } else if step.has("client_keeps") {
            // The client itself only says this of tabs.
            let state = try step.object("client_keeps").controlState()
            control.outboundEditRevision += 1
            let revision = control.outboundEditRevision
            await host.dispatchInput(tabID: session.id, event: .editControl(
                nodeID: control.id, state: state, editRevision: revision, isFinal: true, isFromUser: false
            ))
            #expect(await waitUntil { control.acknowledgedEditRevision == revision })
        } else if step.has("script_changes") {
            let state = try step.object("script_changes").controlState()
            host.emitOps(tabID: session.id, ops: [
                .setControlState(nodeID: control.id, state: state, acknowledgedEditRevision: 0),
            ])
        } else if step.has("page_sets") {
            let attribute = try step.object("page_sets")
            host.emitOps(tabID: session.id, ops: [
                .setAttribute(nodeID: control.id, name: try attribute.string("name"), value: try attribute.string("value")),
            ])
        } else {
            host.emitOps(tabID: session.id, ops: [.removeAttribute(nodeID: control.id, name: try step.string("page_removes"))])
        }
    }

    func check(_ expected: Fixture, place: Comment) async throws {
        // This message comes after all others of the engine.
        host.emitConsole(tabID: session.id, level: .error, message: "last")
        #expect(await waitUntil { self.session.debugDiagnostics.contains { $0.message == "last" } }, place)
        // The client says itself what is wrong with other attributes, such as `disabled="yes"`, and can do so after that message.
        // The kit says what the engine does.
        let messages = session.debugDiagnostics.filter { $0.code != "FYRE-ATTR-001" && $0.message != "last" }
        session.clearDiagnostics()

        #expect(try control?.controlState == expected.object("control_state").controlState(), place)
        let events = heard.events.withLock { events in defer { events = [] }; return events }
        #expect(try events == expected.optional("events") ?? [], place)
        let warnings = try expected.objects("warnings")
        #expect(messages.count == warnings.count, "\(place): \(messages.map(\.message))")
        for (message, warning) in zip(messages, warnings) {
            #expect(message.code == "FYRE-CONSOLE-001" && message.severity == .warning, place)
            // No text is said to contain an empty one.
            let texts = try warning.strings("contains").filter { !$0.isEmpty }
            #expect(texts.allSatisfy(message.message.contains), "\(place): \(message.message)")
            #expect(try !warning.strings("hides").contains { "\(message)".contains($0) }, "\(place): \(message)")
        }
    }

    private var control: FyreNode? { session.store.root?.children.first { $0.kind == .element } }
}
