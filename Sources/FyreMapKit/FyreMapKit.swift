import FyreBridge
import FyreSwiftUI
import MapKit
import SwiftUI

extension FyreElementRegistry {
    /// Lets the pages of your app show maps.
    ///
    /// ```swift
    /// let registry = FyreElementRegistry.standard()
    /// registry.registerMaps()
    /// ```
    ///
    /// A page then has `<Map>`, what stands on it, its controls, and their modifiers, with the names and arguments of MapKit:
    ///
    /// ```xml
    /// <Map style="mapStyle(.standard(elevation: .realistic))">
    ///   <Marker title="Your order" systemImage="shippingbox" latitude="52.52" longitude="13.40" style="tint(.green)"/>
    /// </Map>
    /// ```
    ///
    /// A page can find out from a map where the user is. So a map only shows that if your app also has `FyreLocation`.
    public func registerMaps() {
        // As with a `<List>`, the engine reads the selection, and the page hears `change`.
        registerView("Map", descriptor: FyreElementDescriptor(
            formRole: .control, formRoleAttributes: ["selection"], controlStateSchema: .selection, valueAttributes: ["selection"]
        )) { MapView(node: $0) }
        registerMapContent()
        registerMapContentModifiers()
        registerMapControls()
        registerMapModifiers()
    }
}

/// `<Map>` with the arguments of `Map(position:bounds:interactionModes:selection:scope:content:)`.
private struct MapView: View {
    let node: FyreNode
    @Environment(\.fyreContext) private var page
    @Environment(\.namespaces) private var namespaces
    /// Where the user has moved the map, until the page writes another `position`. It can follow the user, but the map only gets what it may show.
    @State private var position: MapCameraPosition = .automatic

    var body: some View {
        let wanted = page.argument("position", of: node, as: PagePosition.self)?.position
        let initial = page.argument("initialPosition", of: node, as: PagePosition.self)?.position
        let showsUser = page.mayShowUser(on: node, wants: [wanted, initial].contains { $0?.followsUserLocation == true })
        let content = page.content(of: node, as: AnyMapContent.self)
        map(content, at: $position[showsUser: showsUser])
            .modifier(MapSizeLimit())
            .onAppear { position = wanted ?? initial ?? .automatic }
            .onEveryChange(of: wanted) { if let wanted { position = wanted } }
    }

    @ViewBuilder
    private func map(_ content: [FyreContent<AnyMapContent>], at position: Binding<MapCameraPosition>) -> some View {
        let bounds = page.argument("bounds", of: node, as: PageBounds.self)?.bounds
        let modes = page.argument("interactionModes", of: node, as: PageModes.self)?.modes ?? .all
        let scope = node.attributeValue(for: "scope").flatMap { namespaces[$0] }
        if node.attributeValue(for: "selection") != nil {
            Map(position: position, bounds: bounds, interactionModes: modes, selection: selection, scope: scope) {
                ForEach(content) { $0.content }
            }
        } else {
            Map(position: position, bounds: bounds, interactionModes: modes, scope: scope) { ForEach(content) { $0.content } }
        }
    }

    /// The `tag` of what is chosen. Only the page changes it.
    private var selection: Binding<String?> {
        let chosen: String? = if case .selection(let values) = node.controlState { values.first } else { nil }
        return Binding { chosen } set: { page.editControl(node.id, state: .selection(values: $0.map { [$0] } ?? [])) }
    }
}

// MARK: - Its Size

/// Keeps a map as small as Metal needs it.
///
/// A page can ask for a map of any size with a `frame`, and Metal ends the app if a side has more pixels than the chip can do: 8,192 for the oldest Apple TV and
/// in a simulator, and 16,384 for the others. The memory grows with the area: a map with 24 million pixels takes almost 1 GB. So a map gets no more than the
/// largest screen has, which is 8K. The place that the page has given it stays.
struct MapSizeLimit: ViewModifier {
    static let maxSide = 8192.0
    static let maxArea = 7680.0 * 4320

    @Environment(\.displayScale) private var scale
    @Environment(\.fyreContext) private var page

    /// What a map can have of a place with this size, in points. It also covers the safe area next to it.
    static func size(in place: CGSize, insets: EdgeInsets, scale: CGFloat) -> CGSize {
        let width = min(place.width, maxSide / scale - insets.leading - insets.trailing)
        let height = min(place.height, maxSide / scale - insets.top - insets.bottom)
        let shrink = min(1, sqrt(maxArea / max(width * height * scale * scale, 1)))
        return CGSize(width: width * shrink, height: height * shrink)
    }

    func body(content: Content) -> some View {
        GeometryReader { place in
            let size = Self.size(in: place.size, insets: place.safeAreaInsets, scale: scale)
            if size != place.size {
                let _ = page.leaveOut("A part of the <Map>", because: "It is larger than a map can be. It gets \(Int(size.width)) x \(Int(size.height)) points.")
            }
            content.frame(width: size.width, height: size.height).frame(width: place.size.width, height: place.size.height)
        }
    }
}
