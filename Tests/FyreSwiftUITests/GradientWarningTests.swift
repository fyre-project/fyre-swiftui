import SwiftUI
import Testing
import FyreCraneMock
import FyreSwiftUI
import FyreTestSupport

@MainActor
@Suite("Gradients that can't be drawn", .oneAtATime)
struct GradientWarningTests {
    @Test("A value that can't be read is reported with what is allowed, and the rest still works", arguments: [
        (#"<LinearGradient colors="red,.blue" />"#, ["colors": "colors such as red,#0a84ff"]),
        (#"<LinearGradient gradient="red" stops="[.red]" />"#, ["gradient": "no such attribute", "stops": #"JSON such as [{"color": "red", "location": 0}]"#]),
        (#"<LinearGradient colors="red" startPoint="here" endPoint="[0, 1]" />"#, ["startPoint": "topLeading, or 0.5,0", "endPoint": "topLeading, or 0.5,0"]),
        (#"<RadialGradient colors="red" center="" startRadius="-1" endRadius="wide" />"#, ["startRadius": ">= 0", "endRadius": "number"]),
        (#"<AngularGradient colors="red" angle=".degrees(45)" />"#, ["angle": "a number of degrees"]),
        (#"<AngularGradient colors="red" startAngle="a" endAngle="b" />"#, ["startAngle": "a number of degrees", "endAngle": "a number of degrees"]),
        (#"<EllipticalGradient colors="red" startRadiusFraction="a" endRadiusFraction="-2" />"#, ["startRadiusFraction": "number", "endRadiusFraction": ">= 0"]),
        (#"<MeshGradient width="0" height="2" points="[]" />"#, ["width": "above 0"]),
        (#"<LinearGradient stops='[{"color": ".red", "location": 0}]' />"#, ["stops": "JSON such as "]),
        (#"<LinearGradient stops='[{"color": "red"}]' />"#, ["stops": "JSON such as "]),
        (#"<MeshGradient width="1" height="1" points="[0, 0]" colors="red" />"#, ["points": "JSON such as [[0, 0], "]),
        (#"<MeshGradient width="1" height="1" points="[[0, 0, 0]]" colors="red" />"#, ["points": "JSON such as [[0, 0], "]),
        (#"<MeshGradient width="1" height="1" points="[[0, 1e99]]" colors="red" />"#, ["points": "JSON such as [[0, 0], "]),
        (#"<MeshGradient width="1" height="1" bezierPoints="[[0, 0]]" colors="red" />"#, ["bezierPoints": #"JSON such as [{"position": "#]),
        (#"<MeshGradient width="2" height="2" points="[[0, 0], [1, 0]]" colors="red" />"#, ["2 points": "2 by 2"]),
        (#"<MeshGradient width="9223372036854775807" height="2" points="[[0, 0]]" colors="red" />"#, ["1 points": "9223372036854775807 by 2"]),
        (
            #"<MeshGradient width="2" height="2" points="[[0, 0], [1, 0], [0, 1], [1, 1]]" colors="red,red,red,red" background=".gray" colorSpace="sRGB" />"#,
            ["background": "a color", "colorSpace": "device or perceptual"]
        ),
    ])
    func warnings(vml: String, expected: [String: String]) async throws {
        var warnings: [String] = []
        let token = FyreDiagnostics.addObserver { event in
            #expect(event.code == "FYRE-ATTR-001")
            warnings.append(event.message)
        }
        defer { FyreDiagnostics.removeObserver(token) }
        try await show(vml) {
            #expect(await waitUntil { warnings.count >= expected.count })
        }
        #expect(warnings.count == expected.count)
        for (attribute, allowed) in expected {
            #expect(warnings.contains { $0.contains(attribute) && $0.contains(allowed) }, "\(warnings)")
        }
    }

    @Test("A gradient without colors, or with nothing between its circles, reports nothing", arguments: [
        "<LinearGradient />",
        "<MeshGradient />",
        #"<RadialGradient colors="" startRadius="0" endRadius="0" />"#,
        #"<AngularGradient stops='[{"color": "red", "location": 1}, {"color": "blue", "location": 0}]' endAngle="0" />"#,
    ])
    func unusual(vml: String) async throws {
        var warnings: [String] = []
        let token = FyreDiagnostics.addObserver { warnings.append($0.message) }
        defer { FyreDiagnostics.removeObserver(token) }
        try await show(vml) {}
        #expect(warnings == [])
    }

    /// Shows a page in a window until `body` is done and it has been drawn.
    private func show(_ vml: String, until body: () async -> Void) async throws {
        let host = LocalVMLMockHost()
        host.registerRoute("/page", vml: vml)
        let engine = FyreEngine(host: host)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/page"))
        let hasLoaded = await waitUntil { session.hasRenderedBody }
        #expect(hasLoaded)
        let window = HostedWindow(FyreView(session: session), size: CGSize(width: 100, height: 50))
        let isDrawn = await waitUntil { window.hasAppeared && window.draw() != nil }
        #expect(isDrawn)
        await body()
        window.close()
        await engine.shutdown()
    }
}
