#if !os(watchOS)
import Foundation
import SwiftUI
import Testing
import FyreBridge
import FyreSwiftUI

/// Checks that `view` looks the same as `expected`, in light and in dark.
///
/// Each of them gets a window of `size`. If they differ, both drawings are attached to the test.
/// `swift test --attachments-path <folder>` saves them.
@MainActor
public func expectMatch(
    _ view: some View,
    size: CGSize = CGSize(width: 320, height: 240),
    sourceLocation: SourceLocation = #_sourceLocation,
    @ViewBuilder expected: () -> some View
) async {
    for (mode, colorScheme) in [("light", ColorScheme.light), ("dark", .dark)] {
        let expected = await settledDrawing(of: expected(), size: size, colorScheme: colorScheme)
        let actual = await settledDrawing(of: view, size: size, colorScheme: colorScheme) { $0 == expected }
        guard let expected, let actual, !expected.isBlank else {
            Issue.record("There is nothing to compare in \(mode) mode", sourceLocation: sourceLocation)
            continue
        }
        let difference = actual.difference(from: expected)
        // One pixel in 10,000 can be a little darker or lighter where text sits a fraction of a pixel to the side.
        let isMatch = difference < 0.0001
        #expect(
            isMatch,
            "\(difference.formatted(.percent.precision(.fractionLength(2)))) of the pixels differ in \(mode) mode",
            sourceLocation: sourceLocation
        )
        if !isMatch {
            let name = "\(Test.current?.name ?? "")-\(mode)"
            attach(actual, named: "\(name)-actual.png", sourceLocation: sourceLocation)
            attach(expected, named: "\(name)-expected.png", sourceLocation: sourceLocation)
        }
    }
}

/// Checks that a page looks the same as a view written in Swift, in light and in dark.
@MainActor
public func expectMatch(
    _ vml: String,
    size: CGSize = CGSize(width: 320, height: 240),
    sourceLocation: SourceLocation = #_sourceLocation,
    @ViewBuilder expected: () -> some View
) async throws {
    let host = LocalVMLMockHost()
    host.registerRoute("/page", vml: vml)
    let engine = FyreEngine(host: host)
    let session = try await engine.openTab(url: URL(string: "https://fyre.local/page"))
    let hasLoaded = await waitUntil { session.hasRenderedBody }
    #expect(hasLoaded, sourceLocation: sourceLocation)
    await expectMatch(FyreView(session: session), size: size, sourceLocation: sourceLocation, expected: expected)
    await engine.shutdown()
}

/// What `view` draws when it has stopped changing, or as soon as `isExpected` says so.
@MainActor
private func settledDrawing(
    of view: some View,
    size: CGSize,
    colorScheme: ColorScheme,
    isExpected: (Drawing) -> Bool = { _ in false }
) async -> Drawing? {
    // SwiftUI moves a view with an effect, such as a rotation, to the nearest whole pixel. Every element of a page has
    // one and the expected views have none. Made to believe that pixels are this small, it hardly moves them.
    let displayScale: CGFloat = 16
    let window = HostedWindow(
        view
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .environment(\.displayScale, displayScale)
            .withSharpEdges(),
        size: size,
        colorScheme: colorScheme
    )
    defer { window.close() }
    // The space that an iPhone keeps clear for its status bar would take up a whole small window.
    window.hosting.safeAreaRegions = []
    #if os(tvOS)
    // Sooner or later the first button would get the focus, and grow.
    window.window.isUserInteractionEnabled = false
    #endif
    var last: Drawing?
    var unchanged = 0
    _ = await waitUntil {
        guard window.hasAppeared, let drawing = window.draw() else { return false }
        unchanged = drawing == last ? unchanged + 1 : 0
        last = drawing
        return unchanged >= 5 || isExpected(drawing)
    }
    return last
}

extension View {
    /// Since version 26 a list blurs what is close to the edge of the window.
    @ViewBuilder
    fileprivate func withSharpEdges() -> some View {
        #if os(visionOS)
        self
        #else
        if #available(iOS 26, macOS 26, tvOS 26, *) {
            scrollEdgeEffectHidden()
        } else {
            self
        }
        #endif
    }
}

private func attach(_ drawing: Drawing, named name: String, sourceLocation: SourceLocation) {
    guard let png = drawing.png else { return }
    Attachment.record(png, named: name, sourceLocation: sourceLocation)
}
#endif
