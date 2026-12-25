#if os(macOS)
import SwiftUI

/// The button that opens the settings of the app, as SwiftUI's `SettingsLink`. Only a click of the user opens them.
///
/// The children are the label. Without them, it has the label of SwiftUI.
struct SettingsLink: View {
    let node: FyreNode

    var body: some View {
        let label = node.disambiguatedRenderableNonTemplateChildren()
        if label.isEmpty {
            SwiftUI.SettingsLink()
        } else {
            SwiftUI.SettingsLink { ControlLabel(children: label) }
        }
    }
}
#endif
