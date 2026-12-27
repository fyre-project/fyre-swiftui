import FyreSwiftUI
import MapKit
import SwiftUI

extension FyreElementRegistry {
    func registerMapContent() {
        registerContent("Marker") { attributes, page in try marker(attributes, page) }
        registerContent("Annotation") { attributes, page in try annotation(attributes, page) }
        registerContent("UserAnnotation") { attributes, page in
            let anchor: UnitPoint = try attributes.valueIfPresent("anchor") ?? .center
            guard let node = page.node, page.mayShowUser(on: node) else { return AnyMapContent(EmptyMapContent()) }
            return node.hasViews ? AnyMapContent(UserAnnotation(anchor: anchor) { node.childrenViews() }) : AnyMapContent(UserAnnotation())
        }
        registerContent("MapCircle") { attributes, _ in
            let center = try CLLocationCoordinate2D(attributes), radius: Double = try attributes.value("radius")
            // With 1e300 meters, MapKit never comes back.
            guard (0...1e15).contains(radius) else { throw MapError(errorDescription: "'radius' is a number of meters, from 0 to 1e15.") }
            return AnyMapContent(MapCircle(center: center, radius: radius))
        }
        registerContent("MapPolygon") { attributes, _ in
            AnyMapContent(MapPolygon(coordinates: try CLLocationCoordinate2D.list(attributes.value("coordinates"))))
        }
        registerContent("MapPolyline") { attributes, _ in
            let places = try CLLocationCoordinate2D.list(attributes.value("coordinates"))
            let style: MapPolyline.ContourStyle = try attributes.valueIfPresent("contourStyle") ?? .straight
            // MapKit ends the app over a geodesic line without a place. A page has one until its data comes, and a straight one shows nothing, too.
            return AnyMapContent(MapPolyline(coordinates: places, contourStyle: places.isEmpty ? .straight : style))
        }
    }

    func registerMapContentModifiers() {
        registerContentModifier("tint") { arguments in
            let style: AnyShapeStyle = try arguments.value(at: 0)
            return { (part: AnyMapContent) in AnyMapContent(part.tint(style)) }
        }
        registerContentModifier("foregroundStyle") { arguments in
            let style: AnyShapeStyle = try arguments.value(at: 0)
            return { (part: AnyMapContent) in AnyMapContent(part.foregroundStyle(style)) }
        }
        registerContentModifier("stroke") { arguments in
            let style: AnyShapeStyle? = try arguments.valueIfPresent(at: 0), line: StrokeStyle? = try arguments.valueIfPresent("style")
            let width: CGFloat = try arguments.valueIfPresent("lineWidth") ?? 1
            return { (part: AnyMapContent) in
                switch (style, line) {
                case (let style?, let line?): AnyMapContent(part.stroke(style, style: line))
                case (let style?, nil): AnyMapContent(part.stroke(style, lineWidth: width))
                default: AnyMapContent(part.stroke(lineWidth: width))
                }
            }
        }
        registerContentModifier("strokeStyle") { arguments in
            let line: StrokeStyle = try arguments.value("style")
            return { (part: AnyMapContent) in AnyMapContent(part.strokeStyle(style: line)) }
        }
        registerContentModifier("tag") { arguments in
            // A `<Map>` compares it with its `selection`, which can also be nothing.
            let tag: String = try arguments.value(at: 0)
            return { (part: AnyMapContent) in AnyMapContent(part.tag(tag)) }
        }
        registerContentModifier("annotationTitles") { arguments in
            let visibility: Visibility = try arguments.value(at: 0)
            return { (part: AnyMapContent) in AnyMapContent(part.annotationTitles(visibility)) }
        }
        registerContentModifier("annotationSubtitles") { arguments in
            let visibility: Visibility = try arguments.value(at: 0)
            return { (part: AnyMapContent) in AnyMapContent(part.annotationSubtitles(visibility)) }
        }
        registerContentModifier("mapOverlayLevel") { arguments in
            let level: MKOverlayLevel = try arguments.value("level")
            return { (part: AnyMapContent) in AnyMapContent(part.mapOverlayLevel(level: level)) }
        }
    }
}

@MainActor
private func marker(_ attributes: FyreArguments, _ page: FyreRenderContext) throws -> AnyMapContent {
    let place = try CLLocationCoordinate2D(attributes)
    if let node = page.node, node.hasViews { return AnyMapContent(Marker(coordinate: place) { node.childrenViews() }) }
    let title: String = try attributes.valueIfPresent("title") ?? ""
    if let symbol: String = try attributes.valueIfPresent("systemImage") {
        return AnyMapContent(Marker(title, systemImage: symbol, coordinate: place))
    }
    if let image: String = try attributes.valueIfPresent("image") { return AnyMapContent(Marker(title, image: image, coordinate: place)) }
    if let monogram: String = try attributes.valueIfPresent("monogram") {
        return AnyMapContent(Marker(title, monogram: Text(monogram), coordinate: place))
    }
    return AnyMapContent(Marker(title, coordinate: place))
}

/// `<Annotation>` shows its children at the place, and its `title` or the template `label` below.
@MainActor
private func annotation(_ attributes: FyreArguments, _ page: FyreRenderContext) throws -> AnyMapContent {
    let place = try CLLocationCoordinate2D(attributes), title: String = try attributes.valueIfPresent("title") ?? ""
    let anchor: UnitPoint = try attributes.valueIfPresent("anchor") ?? .center
    let accessory: UnitPoint? = try attributes.valueIfPresent("accessoryAnchor")
    guard let node = page.node else { throw MapError(errorDescription: nil) }
    let hasLabel = node.hasTemplate("label")
    @ViewBuilder var label: some View {
        if hasLabel { node.childrenViews(in: "label") } else { Text(title) }
    }
    if let accessory {
        return AnyMapContent(Annotation(coordinate: place, anchor: anchor, accessoryAnchor: accessory) { node.childrenViews() } label: { label })
    }
    return AnyMapContent(Annotation(coordinate: place, anchor: anchor) { node.childrenViews() } label: { label })
}

extension MapPolyline.ContourStyle: AddOnValue {
    package init?(_ syntax: FyreSyntax) {
        switch syntax.member {
        case "straight": self = .straight
        case "geodesic": self = .geodesic
        default: return nil
        }
    }
}

extension MKOverlayLevel: AddOnValue {
    package init?(_ syntax: FyreSyntax) {
        switch syntax.member {
        case "aboveRoads": self = .aboveRoads
        case "aboveLabels": self = .aboveLabels
        default: return nil
        }
    }
}
