import SwiftUI
#if os(macOS) && SWIFT_PACKAGE
import FyreSwiftUI
#endif

/// Notes when SwiftUI has shown `content`, and turns Reduce Motion off for it.
public struct HostedRoot<Content: View>: View {
    @MainActor
    private final class Appearance {
        var hasAppeared = false
    }

    private let content: Content
    private let appearance = Appearance()

    /// Whether SwiftUI has shown the view.
    public var hasAppeared: Bool { appearance.hasAppeared }

    public init(content: Content) {
        self.content = content
    }

    public var body: some View {
        content
            .onAppear { appearance.hasAppeared = true }
            // Things move in the tests, whatever is set on this device. On GitHub's Mac, for example, they do not.
            .environment(\._accessibilityReduceMotion, false)
            #if os(macOS) && SWIFT_PACKAGE
            // The preview of a file is a window that everybody sees.
            .environment(\.fyreHasPreview, false)
            #endif
    }
}
