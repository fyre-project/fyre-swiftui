import SwiftUI

/// Notes when SwiftUI has shown `content`.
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
        content.onAppear { appearance.hasAppeared = true }
    }
}
