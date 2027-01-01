import Foundation
import SwiftUI
import Testing
import FyreCraneMock
import FyreSwiftUI

/// Checks that two drawings look the same. If they differ, both are attached to the test. `name` says which ones of the test they are.
@MainActor
public func expectMatch(_ actual: Drawing, _ expected: Drawing, _ name: String, sourceLocation: SourceLocation = #_sourceLocation) {
    let isMatch = actual.looksLike(expected)
    #expect(isMatch, "The drawings differ by \(actual.difference(from: expected)) (\(name))", sourceLocation: sourceLocation)
    guard !isMatch else { return }
    // The name of a test with arguments has colons, and GitHub saves no file with one.
    let file = "\(Test.current?.name ?? "")-\(name)".replacing(":", with: "")
    attach(actual, named: "\(file)-actual.png", sourceLocation: sourceLocation)
    attach(expected, named: "\(file)-expected.png", sourceLocation: sourceLocation)
}

private func attach(_ drawing: Drawing, named name: String, sourceLocation: SourceLocation) {
    guard let png = drawing.png else { return }
    Attachment.record(png, named: name, sourceLocation: sourceLocation)
}

#if !os(watchOS)
/// Checks that `view` looks the same as `expected`, in light and in dark.
///
/// Each of them is one view, and gets a window of `size`. On iOS, several views would each get a part of it. If they differ, both
/// drawings are attached to the test.
/// `swift test --attachments-path <folder>` saves them, if the folder exists.
///
/// `patience` says how long `expected` has to stay the same before it counts as finished.
@MainActor
public func expectMatch(
    _ view: some View,
    size: CGSize = CGSize(width: 320, height: 240),
    patience: Duration = .milliseconds(100),
    sourceLocation: SourceLocation = #_sourceLocation,
    @ViewBuilder expected: () -> some View
) async {
    for (mode, colorScheme) in [("light", ColorScheme.light), ("dark", .dark)] {
        guard let expected = await drawing(of: expected(), size: size, colorScheme: colorScheme, patience: patience),
              !expected.isBlank,
              let actual = await drawing(of: view, size: size, colorScheme: colorScheme, expected: expected)
        else {
            Issue.record("There is nothing to compare in \(mode) mode", sourceLocation: sourceLocation)
            continue
        }
        expectMatch(actual, expected, mode, sourceLocation: sourceLocation)
    }
}

/// Checks that a page looks the same as a view written in Swift, in light and in dark.
@MainActor
public func expectMatch(
    _ vml: String,
    registry: FyreElementRegistry = .standard(),
    size: CGSize = CGSize(width: 320, height: 240),
    patience: Duration = .milliseconds(100),
    sourceLocation: SourceLocation = #_sourceLocation,
    @ViewBuilder expected: () -> some View
) async throws {
    let host = LocalVMLMockHost()
    host.registerRoute("/page", vml: vml)
    let engine = FyreEngine(host: host, registry: registry)
    let session = try await engine.openTab(url: URL(string: "https://fyre.local/page"))
    let hasLoaded = await waitUntil { session.hasRenderedBody }
    #expect(hasLoaded, sourceLocation: sourceLocation)
    await expectMatch(
        FyreView(session: session), size: size, patience: patience, sourceLocation: sourceLocation, expected: expected
    )
    await engine.shutdown()
}

/// What `draw` returns when it has stopped changing.
///
/// A drawing that looks like `expected` has to stay that way for a moment. One that does not yet gets more time, and
/// one in a single color gets the most: on a slow machine, a window stays empty for a while.
///
/// `patience` says how long a drawing has to stay the same if nothing is expected.
@MainActor
public func settledDrawing(
    expected: Drawing? = nil,
    patience shortest: Duration = .milliseconds(100),
    timeout: Duration = .seconds(30),
    draw: @MainActor () -> Drawing?
) async -> Drawing? {
    #if os(tvOS)
    // For some seconds after the start of an app, an Apple TV leaves room for colors that are brighter than any it can show.
    // White is darker until then.
    _ = await waitUntil { sceneOfApp.screen.currentEDRHeadroom <= sceneOfApp.screen.potentialEDRHeadroom }
    #endif
    var last: Drawing?
    var unchanged = 0
    var stillSince = ContinuousClock.now
    var patience = Duration.zero
    #if os(macOS)
    let pollInterval: Duration = .milliseconds(5)
    #else
    let pollInterval: Duration = .milliseconds(15)
    #endif
    _ = await waitUntil(timeout: timeout, minimumChecks: 10, pollInterval: pollInterval) {
        guard let drawing = draw() else { return false }
        guard drawing != last else {
            unchanged += 1
            return unchanged >= 5 && stillSince.duration(to: .now) >= patience
        }
        last = drawing
        unchanged = 0
        patience = if drawing.isBlank {
            .seconds(15)
        } else {
            switch expected.map(drawing.looksLike) {
            case nil: shortest
            case true?: .milliseconds(250)
            case false?: .seconds(1)
            }
        }
        // Not before the comparison. It can take many seconds, and nothing moves meanwhile.
        stillSince = .now
        return false
    }
    return last
}

@MainActor
private func drawing(
    of view: some View,
    size: CGSize,
    colorScheme: ColorScheme,
    expected: Drawing? = nil,
    patience: Duration = .milliseconds(100)
) async -> Drawing? {
    let window = HostedWindow(
        view
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // On macOS the window of a test is not active, where every button is grey.
            .environment(\.appearsActive, true)
            // On a Mac with a mouse a scroll bar takes up space, and macOS can find the mouse in the middle of a test.
            .scrollIndicators(.never)
            .withSharpEdges(),
        size: size,
        colorScheme: colorScheme
    )
    defer { window.close() }
    window.ignoreSafeArea()
    #if os(tvOS)
    // Sooner or later the first button would get the focus, and grow.
    window.window.isUserInteractionEnabled = false
    #endif
    return await settledDrawing(expected: expected, patience: patience) {
        guard window.hasAppeared else { return nil }
        #if os(macOS)
        // SwiftUI gives the first text control of a new window the focus, a page does not. macOS 27.0 draws the cursor.
        window.window.makeFirstResponder(nil)
        #endif
        return window.draw()
    }
}

extension View {
    /// On iOS and tvOS, a list blurs what is close to the edge of the window.
    @ViewBuilder
    fileprivate func withSharpEdges() -> some View {
        #if os(iOS) || os(tvOS)
        scrollEdgeEffectHidden()
        #else
        self
        #endif
    }
}
#endif
