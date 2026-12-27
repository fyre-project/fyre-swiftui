import FyreSwiftUI
import MapKit
import SwiftUI

extension FyreElementRegistry {
    func registerMapControls() {
        registerControl("MapCompass") { MapCompass(scope: $0) }
        registerControl("MapUserLocationButton", findsUser: true) { MapUserLocationButton(scope: $0) }
        #if os(watchOS)
        // Without a heading, this one is the button for the location, too.
        registerControl("MapLocationCompass", findsUser: true) { MapLocationCompass(scope: $0) }
        #else
        registerControl("MapPitchToggle") { MapPitchToggle(scope: $0) }
        registerView("MapScaleView") { ScaleView(node: $0) }
        #endif
        #if os(macOS)
        registerControl("MapPitchSlider") { MapPitchSlider(scope: $0) }
        registerControl("MapZoomStepper") { MapZoomStepper(scope: $0) }
        #endif
    }

    /// A control that belongs to the map around it, or to the one with the same `mapScope`.
    private func registerControl<Control: View>(
        _ name: String, findsUser: Bool = false, _ make: @escaping @MainActor (Namespace.ID?) -> Control
    ) {
        registerView(name) { ScopedControl<Control>(node: $0, findsUser: findsUser, make: make) }
    }

    func registerMapModifiers() {
        registerViewModifier("mapStyle") { MapStyleModifier(style: try $0.value(at: 0)) }
        registerViewModifier("mapControls") { MapControlsModifier(controls: try $0.value("content")) }
        registerViewModifier("mapControlVisibility") { MapControlVisibility(visibility: try $0.value(at: 0)) }
        registerViewModifier("mapScope") { MapScopeModifier(name: try $0.value(at: 0)) }
        registerViewModifier("onMapCameraChange") { try CameraChange($0) }
    }
}

private struct ScopedControl<Control: View>: View {
    let node: FyreNode
    let findsUser: Bool
    let make: @MainActor (Namespace.ID?) -> Control
    @Environment(\.fyreContext) private var page
    @Environment(\.namespaces) private var namespaces

    var body: some View {
        if !findsUser || page.mayShowUser(on: node) { make(node.attributeValue(for: "scope").flatMap { namespaces[$0] }) }
    }
}

#if !os(watchOS)
private struct ScaleView: View {
    let node: FyreNode
    @Environment(\.fyreContext) private var page
    @Environment(\.namespaces) private var namespaces

    var body: some View {
        let edge = page.argument("anchorEdge", of: node, as: HorizontalEdge.self) ?? .leading
        MapScaleView(anchorEdge: edge, scope: node.attributeValue(for: "scope").flatMap { namespaces[$0] })
    }
}
#endif

private struct MapStyleModifier: ViewModifier {
    let style: MapStyle

    func body(content: Content) -> some View { content.mapStyle(style) }
}

private struct MapControlsModifier: ViewModifier {
    let controls: FyreTemplate

    func body(content: Content) -> some View { content.mapControls { controls } }
}

private struct MapControlVisibility: ViewModifier {
    let visibility: Visibility

    func body(content: Content) -> some View { content.mapControlVisibility(visibility) }
}

/// `mapScope(cards)`, where `cards` is the id of a `<NamespaceContext>`.
private struct MapScopeModifier: ViewModifier {
    let name: String
    @Environment(\.fyreContext) private var page
    @Environment(\.namespaces) private var namespaces

    func body(content: Content) -> some View {
        if let scope = namespaces[name] { content.mapScope(scope) } else { content }
    }
}

/// `onMapCameraChange(frequency: .onEnd, perform: moved)` tells the page which part of the world the map shows.
private struct CameraChange: ViewModifier {
    private struct Place: Encodable {
        let latitude, longitude: Double

        init(_ place: CLLocationCoordinate2D) { (latitude, longitude) = (place.latitude, place.longitude) }
    }

    /// The names are those of `MapCameraUpdateContext`, `MapCamera` and `MKCoordinateRegion`.
    private struct Detail: Encodable {
        struct Camera: Encodable { let centerCoordinate: Place, distance, heading, pitch: Double }
        struct Span: Encodable { let latitudeDelta, longitudeDelta: Double }
        struct Region: Encodable { let center: Place, span: Span }

        let camera: Camera, region: Region

        init(_ context: MapCameraUpdateContext) {
            camera = Camera(
                centerCoordinate: Place(context.camera.centerCoordinate), distance: context.camera.distance,
                heading: context.camera.heading, pitch: context.camera.pitch
            )
            region = Region(center: Place(context.region.center), span: Span(
                latitudeDelta: context.region.span.latitudeDelta, longitudeDelta: context.region.span.longitudeDelta
            ))
        }
    }

    let event: FyreEventName
    let frequency: MapCameraUpdateFrequency
    @Environment(\.fyreContext) private var page

    init(_ arguments: FyreArguments) throws {
        event = try arguments.value("perform")
        frequency = try arguments.valueIfPresent("frequency") ?? .onEnd
    }

    func body(content: Content) -> some View {
        content.onMapCameraChange(frequency: frequency) { context in page.send(event, Detail(context)) }
    }
}

// MARK: - Types

extension MapCameraUpdateFrequency: AddOnValue {
    package init?(_ syntax: FyreSyntax) {
        switch syntax.member {
        case "onEnd": self = .onEnd
        case "continuous": self = .continuous
        default: return nil
        }
    }
}

extension MapStyle: AddOnValue {
    package init?(_ syntax: FyreSyntax) throws {
        if let standard = try syntax.call("standard", { try Self.standard($0) }) {
            self = standard
        } else if let imagery = try syntax.call("imagery", { try Self.imagery(elevation: $0.valueIfPresent("elevation") ?? .automatic) }) {
            self = imagery
        } else if let hybrid = try syntax.call("hybrid", { try Self.hybrid($0) }) {
            self = hybrid
        } else {
            return nil
        }
    }

    @MainActor
    private static func standard(_ arguments: FyreArguments) throws -> Self {
        let elevation: Elevation = try arguments.valueIfPresent("elevation") ?? .automatic
        let emphasis: StandardEmphasis = try arguments.valueIfPresent("emphasis") ?? .automatic
        let places: PointOfInterestCategories = try arguments.valueIfPresent("pointsOfInterest") ?? .all
        let showsTraffic: Bool = try arguments.valueIfPresent("showsTraffic") ?? false
        return .standard(elevation: elevation, emphasis: emphasis, pointsOfInterest: places, showsTraffic: showsTraffic)
    }

    @MainActor
    private static func hybrid(_ arguments: FyreArguments) throws -> Self {
        let elevation: Elevation = try arguments.valueIfPresent("elevation") ?? .automatic
        let places: PointOfInterestCategories = try arguments.valueIfPresent("pointsOfInterest") ?? .all
        let showsTraffic: Bool = try arguments.valueIfPresent("showsTraffic") ?? false
        return .hybrid(elevation: elevation, pointsOfInterest: places, showsTraffic: showsTraffic)
    }
}

extension MapStyle.Elevation: AddOnValue {
    package init?(_ syntax: FyreSyntax) {
        switch syntax.member {
        case "automatic": self = .automatic
        case "flat": self = .flat
        case "realistic": self = .realistic
        default: return nil
        }
    }
}

extension MapStyle.StandardEmphasis: AddOnValue {
    package init?(_ syntax: FyreSyntax) {
        switch syntax.member {
        case "automatic": self = .automatic
        case "muted": self = .muted
        default: return nil
        }
    }
}

/// `.all`, `.excludingAll`, `.including([.restaurant, .cafe])` or `.excluding([.parking])`
extension PointOfInterestCategories: AddOnValue {
    package init?(_ syntax: FyreSyntax) throws {
        switch syntax.member {
        case "all": self = .all
        case "excludingAll": self = .excludingAll
        default:
            let categories: Self? = try syntax.call("including") { .including(try $0.value(at: 0, as: [PageCategory].self).map(\.category)) }
                ?? syntax.call("excluding") { .excluding(try $0.value(at: 0, as: [PageCategory].self).map(\.category)) }
            guard let categories else { return nil }
            self = categories
        }
    }
}

/// `.cafe`: the raw value of MapKit is `MKPOICategoryCafe`.
private struct PageCategory: AddOnValue {
    let category: MKPointOfInterestCategory

    init?(_ syntax: FyreSyntax) {
        guard let name = syntax.member, let first = name.first else { return nil }
        category = MKPointOfInterestCategory(rawValue: "MKPOICategory" + first.uppercased() + name.dropFirst())
    }
}
