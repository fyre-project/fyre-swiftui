#if os(macOS)
import Observation
import SwiftUI

/// Whether SwiftUI animates how a view goes. In macOS 27.0 it does not, and the view is gone at once.
///
/// Needs the ``Testing/Trait/oneAtATime`` trait.
@MainActor
public func animatesRemovedViews() async -> Bool {
    let model = LeavingViews.Model()
    let window = HostedWindow(LeavingViews(model: model), size: CGSize(width: 100, height: 100))
    defer { window.close() }
    _ = await waitUntil { window.hasAppeared }
    withAnimation(.linear(duration: 1000)) { model.areShown = false }
    _ = await waitUntil {
        window.layout()
        return model.isTextGone
    }
    return !model.isRectangleGone
}

private struct LeavingViews: View {
    @MainActor
    @Observable
    final class Model {
        var areShown = true
        @ObservationIgnored var isRectangleGone = false
        @ObservationIgnored var isTextGone = false
    }

    let model: Model

    var body: some View {
        ZStack {
            if model.areShown {
                Rectangle().transition(.opacity).onDisappear { model.isRectangleGone = true }
            }
            // It goes at once, which says when SwiftUI has seen the change.
            if model.areShown {
                Text("Text").transition(.identity).onDisappear { model.isTextGone = true }
            }
        }
        // Without this, macOS 27.3 does not animate it, either.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
#endif
