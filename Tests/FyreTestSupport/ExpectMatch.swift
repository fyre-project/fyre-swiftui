#if !os(watchOS)
import Foundation
import SwiftUI
import Testing
import FyreBridge
import FyreSwiftUI

/// Checks that `view` looks the same as `expected`, in light and in dark.
///
/// Each of them gets a window of `size`. If they differ, both drawings are attached to the test.
/// `swift test --attachments-path <folder>` saves them, if the folder exists.
@MainActor
public func expectMatch(
    _ view: some View,
    size: CGSize = CGSize(width: 320, height: 240),
    sourceLocation: SourceLocation = #_sourceLocation,
    @ViewBuilder expected: () -> some View
) async {
    for (mode, colorScheme) in [("light", ColorScheme.light), ("dark", .dark)] {
        guard let expected = await drawing(of: expected(), size: size, colorScheme: colorScheme), !expected.isBlank,
              let actual = await drawing(of: view, size: size, colorScheme: colorScheme, expected: expected)
        else {
            Issue.record("There is nothing to compare in \(mode) mode", sourceLocation: sourceLocation)
            continue
        }
        let isMatch = actual.looksLike(expected)
        #expect(
            isMatch,
            "The drawings differ by \(actual.difference(from: expected)) in \(mode) mode",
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
    registry: FyreElementRegistry = .standard(),
    size: CGSize = CGSize(width: 320, height: 240),
    sourceLocation: SourceLocation = #_sourceLocation,
    @ViewBuilder expected: () -> some View
) async throws {
    let host = LocalVMLMockHost()
    host.registerRoute("/page", vml: vml)
    let engine = FyreEngine(host: host, registry: registry)
    let session = try await engine.openTab(url: URL(string: "https://fyre.local/page"))
    let hasLoaded = await waitUntil { session.hasRenderedBody }
    #expect(hasLoaded, sourceLocation: sourceLocation)
    await expectMatch(FyreView(session: session), size: size, sourceLocation: sourceLocation, expected: expected)
    await engine.shutdown()
}

/// What `draw` returns when it has stopped changing.
///
/// A drawing that looks like `expected` has to stay that way for a moment. One that does not yet gets more time, and
/// one in a single color gets the most: on a slow machine, a window stays empty for a while.
@MainActor
public func settledDrawing(expected: Drawing? = nil, draw: @MainActor () -> Drawing?) async -> Drawing? {
    var last: Drawing?
    var unchanged = 0
    var stillSince = ContinuousClock.now
    var patience = Duration.zero
    _ = await waitUntil {
        guard let drawing = draw() else { return false }
        guard drawing != last else {
            unchanged += 1
            return unchanged >= 5 && stillSince.duration(to: .now) >= patience
        }
        last = drawing
        unchanged = 0
        stillSince = .now
        patience = if drawing.isBlank {
            .seconds(15)
        } else {
            switch expected.map(drawing.looksLike) {
            case nil: .milliseconds(100)
            case true?: .milliseconds(250)
            case false?: .seconds(1)
            }
        }
        return false
    }
    return last
}

@MainActor
private func drawing(
    of view: some View,
    size: CGSize,
    colorScheme: ColorScheme,
    expected: Drawing? = nil
) async -> Drawing? {
    // SwiftUI moves a view with an effect, such as a rotation, to the nearest whole pixel. Every element of a page has
    // one and the expected views have none. Made to believe that pixels are this small, it hardly moves them.
    let displayScale: CGFloat = 16
    let content = view
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.displayScale, displayScale)
        // On macOS the window of a test is not active, where every button is grey.
        .environment(\.appearsActive, true)
        // On a Mac with a mouse a scroll bar takes up space, and macOS can find the mouse in the middle of a test.
        .scrollIndicators(.never)
        .withSharpEdges()
    #if os(tvOS)
    // Sooner or later the first button would get the focus, and grow.
    let window = HostedWindow(ComesLater { content }, size: size, colorScheme: colorScheme, takesFocus: false)
    #else
    let window = HostedWindow(content, size: size, colorScheme: colorScheme)
    #endif
    defer { window.close() }
    // The space that an iPhone keeps clear for its status bar would take up a whole small window.
    #if os(macOS)
    window.hosting.safeAreaRegions = []
    #else
    // A stack has controllers of its own, which only take this from the one around them.
    let space = window.window.safeAreaInsets
    window.hosting.additionalSafeAreaInsets = UIEdgeInsets(
        top: -space.top, left: -space.left, bottom: -space.bottom, right: -space.right
    )
    #endif
    return await settledDrawing(expected: expected) { window.hasAppeared ? window.draw() : nil }
}

#if os(tvOS)
/// Tabs and sidebars that are there when a window opens look different, because the system wants to give them the focus. A
/// page is never there so early.
private struct ComesLater<Content: View>: View {
    @ViewBuilder let content: Content
    @State private var isThere = false

    var body: some View {
        ZStack { if isThere { content } }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .task {
                try? await Task.sleep(for: .milliseconds(500))
                isThere = true
            }
    }
}
#endif

extension View {
    /// Since iOS 26 and tvOS 26 a list blurs what is close to the edge of the window.
    @ViewBuilder
    fileprivate func withSharpEdges() -> some View {
        #if os(iOS) || os(tvOS)
        if #available(iOS 26, tvOS 26, *) {
            scrollEdgeEffectHidden()
        } else {
            self
        }
        #else
        self
        #endif
    }
}

private func attach(_ drawing: Drawing, named name: String, sourceLocation: SourceLocation) {
    guard let png = drawing.png else { return }
    Attachment.record(png, named: name, sourceLocation: sourceLocation)
}
#endif
