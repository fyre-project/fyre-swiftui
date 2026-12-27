import CoreLocation
import FyreSwiftUI
import MapKit
import SwiftUI

/// Something on a map that a page writes wrong.
struct MapError: LocalizedError {
    let errorDescription: String?
}

extension CLLocationCoordinate2D {
    /// The place of an element, by its attributes `latitude` and `longitude`.
    @MainActor
    init(_ attributes: FyreArguments) throws {
        try self.init(checking: attributes.value("latitude"), attributes.value("longitude"))
    }

    /// MapKit ends the app over some places that are not in the world.
    fileprivate init(checking latitude: Double, _ longitude: Double) throws {
        let place = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        guard CLLocationCoordinate2DIsValid(place) else {
            throw MapError(errorDescription: "There is no place at latitude \(latitude) and longitude \(longitude).")
        }
        self = place
    }

    /// The places of a line or an area: `[[52.52, 13.40], [52.51, 13.42]]`. They can be thousands, so this is read as JSON.
    static func list(_ text: String?) throws -> [CLLocationCoordinate2D] {
        guard let text, let pairs = try? JSONDecoder().decode([[Double]].self, from: Data(text.utf8)), pairs.allSatisfy({ $0.count == 2 })
        else { throw MapError(errorDescription: "'coordinates' has to be a list of places, such as [[52.52, 13.40], [52.51, 13.42]].") }
        return try pairs.map { try CLLocationCoordinate2D(checking: $0[0], $0[1]) }
    }
}

/// `CLLocationCoordinate2D(latitude: 52.52, longitude: 13.40)`
private struct PagePlace: AddOnValue {
    let place: CLLocationCoordinate2D

    init?(_ syntax: FyreSyntax) throws {
        let make = { (arguments: FyreArguments) in try CLLocationCoordinate2D(arguments) }
        guard let place = try syntax.call("CLLocationCoordinate2D", make) ?? syntax.call("init", make) else { return nil }
        self.place = place
    }
}

/// `MKCoordinateRegion(center: …, latitudinalMeters: 500, longitudinalMeters: 500)`, or with
/// `span: MKCoordinateSpan(latitudeDelta: 0.1, longitudeDelta: 0.1)`.
private struct PageRegion: AddOnValue {
    let region: MKCoordinateRegion

    init?(_ syntax: FyreSyntax) throws {
        let make = { (arguments: FyreArguments) in
            let center = try arguments.value("center", as: PagePlace.self).place
            if let span: PageSpan = try arguments.valueIfPresent("span") { return MKCoordinateRegion(center: center, span: span.span) }
            // MapKit ends the app if these are below 0.
            let height: Double = try arguments.value("latitudinalMeters"), width: Double = try arguments.value("longitudinalMeters")
            return MKCoordinateRegion(center: center, latitudinalMeters: max(height, 0), longitudinalMeters: max(width, 0))
        }
        guard let region = try syntax.call("MKCoordinateRegion", make) ?? syntax.call("init", make) else { return nil }
        self.region = region
    }
}

private struct PageSpan: AddOnValue {
    let span: MKCoordinateSpan

    init?(_ syntax: FyreSyntax) throws {
        let make = { (arguments: FyreArguments) in
            let height: Double = try arguments.value("latitudeDelta"), width: Double = try arguments.value("longitudeDelta")
            return MKCoordinateSpan(latitudeDelta: min(max(height, 0), 180), longitudeDelta: min(max(width, 0), 360))
        }
        guard let span = try syntax.call("MKCoordinateSpan", make) ?? syntax.call("init", make) else { return nil }
        self.span = span
    }
}

/// `.automatic`, `.region(…)`, `.camera(MapCamera(centerCoordinate: …, distance: 900))`, or `.userLocation(fallback: .automatic)`.
struct PagePosition: AddOnValue {
    let position: MapCameraPosition

    init?(_ syntax: FyreSyntax) throws {
        let position: MapCameraPosition? = try syntax.call("automatic") { _ in .automatic }
            ?? syntax.call("region") { .region(try $0.value(at: 0, as: PageRegion.self).region) }
            ?? syntax.call("camera") { .camera(try $0.value(at: 0, as: PageCamera.self).camera) }
            ?? syntax.call("userLocation") {
                .userLocation(
                    followsHeading: try $0.valueIfPresent("followsHeading") ?? false,
                    fallback: try $0.value("fallback", as: PagePosition.self).position
                )
            }
        guard let position else { return nil }
        self.position = position
    }
}

private struct PageCamera: AddOnValue {
    let camera: MapCamera

    init?(_ syntax: FyreSyntax) throws {
        let make = { (arguments: FyreArguments) in
            MapCamera(
                centerCoordinate: try arguments.value("centerCoordinate", as: PagePlace.self).place,
                distance: max(try arguments.value("distance"), 0),
                heading: try arguments.valueIfPresent("heading") ?? 0,
                pitch: try arguments.valueIfPresent("pitch") ?? 0
            )
        }
        guard let camera = try syntax.call("MapCamera", make) ?? syntax.call("init", make) else { return nil }
        self.camera = camera
    }
}

/// `MapCameraBounds(centerCoordinateBounds: MKCoordinateRegion(…), minimumDistance: 500)`
struct PageBounds: AddOnValue {
    let bounds: MapCameraBounds

    init?(_ syntax: FyreSyntax) throws {
        let make = { (arguments: FyreArguments) in
            let lowest: Double? = try arguments.valueIfPresent("minimumDistance"), highest: Double? = try arguments.valueIfPresent("maximumDistance")
            guard let region: PageRegion = try arguments.valueIfPresent("centerCoordinateBounds") else {
                return MapCameraBounds(minimumDistance: lowest, maximumDistance: highest)
            }
            return MapCameraBounds(centerCoordinateBounds: region.region, minimumDistance: lowest, maximumDistance: highest)
        }
        guard let bounds = try syntax.call("MapCameraBounds", make) ?? syntax.call("init", make) else { return nil }
        self.bounds = bounds
    }
}

/// `.all`, `.zoom`, or `[.pan, .zoom]`
struct PageModes: AddOnValue {
    let modes: MapInteractionModes

    init?(_ syntax: FyreSyntax) throws {
        let names = syntax.elements?.map(\.member) ?? [syntax.member]
        var modes: MapInteractionModes = []
        for name in names {
            switch name {
            case "all": modes.formUnion(.all)
            case "pan": modes.insert(.pan)
            case "zoom": modes.insert(.zoom)
            case "rotate": modes.insert(.rotate)
            case "pitch": modes.insert(.pitch)
            default: return nil
            }
        }
        self.modes = modes
    }
}
