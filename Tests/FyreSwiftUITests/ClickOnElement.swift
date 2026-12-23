#if os(macOS)
import SwiftUI
@testable import FyreSwiftUI
import FyreBridge
import FyreTestSupport

extension HostedWindow {
    /// Clicks the middle of an element of the page that `session` shows in this window.
    func click(_ nodeID: FyreNodeID, in session: FyreTabSession) async -> Bool {
        session.receiveMeasurementRequest(.untilStopped)
        guard let box = await waitUntilStill({ session.geometry.layoutBox(for: nodeID) }) else { return false }
        click(global: CGRect(x: box.x, y: box.y, width: box.width, height: box.height)
            .offsetBy(dx: session.originInWindow.x, dy: session.originInWindow.y))
        return true
    }
}
#endif
