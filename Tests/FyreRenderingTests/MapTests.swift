#if !os(watchOS)
import Foundation
import MapKit
import SwiftUI
import Synchronization
import Testing
import FyreBridge
import FyreCraneMock
@testable import FyreMapKit
import FyreSwiftUI
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

#if os(macOS)
private typealias PlatformView = NSView
#else
private typealias PlatformView = UIView
#endif

/// The package for MapKit. The picture of a map depends on what the network delivers. So these tests compare what the map inside holds with the same map
/// in Swift.
@MainActor
@Suite("Maps", .oneAtATime)
struct MapTests {
    private let registry: FyreElementRegistry = {
        let registry = FyreElementRegistry.standard()
        registry.registerMaps()
        return registry
    }()

    private static let size = CGSize(width: 320, height: 240)
    private static let berlin = CLLocationCoordinate2D(latitude: 52.52, longitude: 13.4)
    private static let munich = CLLocationCoordinate2D(latitude: 48.14, longitude: 11.58)

    /// What a map shows, without what loads.
    private struct Contents: Equatable, CustomStringConvertible {
        var parts: [String]
        var place: [Double]
        var description: String { "\(parts.joined(separator: "\n")) at \(place)" }

        @MainActor
        init(_ map: MKMapView) {
            func text(_ place: CLLocationCoordinate2D) -> String { String(format: "%.4f %.4f", place.latitude, place.longitude) }
            parts = (map.annotations.map { "\(text($0.coordinate)) \(($0.title ?? nil) ?? "")" } + map.overlays.map {
                "\(type(of: $0)) \(text($0.coordinate)) \(Int($0.boundingMapRect.width)) \(Int($0.boundingMapRect.height))"
            }).sorted()
            parts.append("scroll \(map.isScrollEnabled) zoom \(map.isZoomEnabled)")
            #if !os(tvOS)
            parts.append("rotate \(map.isRotateEnabled) pitch \(map.isPitchEnabled)")
            #endif
            parts.append("\(type(of: map.preferredConfiguration)) \(map.preferredConfiguration.elevationStyle.rawValue)")
            let insets = map.safeAreaInsets
            parts.append("\(map.convert(map.bounds, to: nil)) inside of \(insets.top) \(insets.left) \(insets.bottom) \(insets.right)")
            place = [map.region.center.latitude, map.region.center.longitude, map.region.span.latitudeDelta].map { ($0 * 100).rounded() / 100 }
        }
    }

    private func map(in view: PlatformView) -> MKMapView? {
        (view as? MKMapView) ?? view.subviews.lazy.compactMap { map(in: $0) }.first
    }

    private func map(in window: HostedWindow<some View>) -> MKMapView? {
        #if os(macOS)
        map(in: window.hosting)
        #else
        map(in: window.hosting.view)
        #endif
    }

    /// Whether MapKit shows its button for the user's location.
    private func hasLocationButton(_ window: HostedWindow<some View>) -> Bool {
        func has(_ view: PlatformView) -> Bool { String(describing: type(of: view)).contains("UserTracking") || view.subviews.contains(where: has) }
        #if os(macOS)
        return has(window.hosting)
        #else
        return has(window.hosting.view)
        #endif
    }

    private func contents(of window: HostedWindow<some View>) async -> Contents? {
        #expect(await waitUntil { window.hasAppeared && map(in: window) != nil })
        return await waitUntilStill { map(in: window).map(Contents.init) }
    }

    private func open(_ page: String) async throws -> (LocalVMLMockHost, FyreEngine, FyreTabSession) {
        let host = LocalVMLMockHost()
        host.registerRoute("/page", vml: page)
        let engine = FyreEngine(host: host, registry: registry)
        let session = try await engine.openTab(url: URL(string: "https://fyre.local/page"))
        #expect(await waitUntil { session.hasRenderedBody })
        return (host, engine, session)
    }

    private func expect(
        _ page: String, sourceLocation: SourceLocation = #_sourceLocation, @ViewBuilder is map: () -> some View
    ) async throws {
        let stock = HostedWindow(map(), size: Self.size)
        let expected = try #require(await contents(of: stock), sourceLocation: sourceLocation)
        stock.close()
        let (_, engine, session) = try await open(page)
        let window = HostedWindow(FyreView(session: session), size: Self.size)
        let actual = await contents(of: window)
        #expect(actual == expected, sourceLocation: sourceLocation)
        window.close()
        await engine.shutdown()
    }

    @Test("Markers, annotations, lines, areas and circles stand where they stand in Swift")
    func parts() async throws {
        try await expect("""
        <Map>
            <Marker title="Your order" systemImage="shippingbox" latitude="52.52" longitude="13.4" style="tint(.green)"/>
            <Annotation title="Shop" latitude="48.14" longitude="11.58"><Image systemName="cart"/></Annotation>
            <MapPolyline coordinates="[[52.52, 13.4], [48.14, 11.58]]" style="stroke(.blue, lineWidth: 4)"/>
            <MapPolygon coordinates="[[52, 13], [51, 12], [50, 13]]" style="foregroundStyle(.red.opacity(0.4))"/>
            <MapCircle latitude="52.52" longitude="13.4" radius="20000"/>
        </Map>
        """) {
            Map {
                Marker("Your order", systemImage: "shippingbox", coordinate: Self.berlin).tint(.green)
                Annotation("Shop", coordinate: Self.munich) { Image(systemName: "cart") }
                MapPolyline(coordinates: [Self.berlin, Self.munich]).stroke(.blue, lineWidth: 4)
                MapPolygon(coordinates: [
                    .init(latitude: 52, longitude: 13), .init(latitude: 51, longitude: 12), .init(latitude: 50, longitude: 13),
                ]).foregroundStyle(.red.opacity(0.4))
                MapCircle(center: Self.berlin, radius: 20_000)
            }
        }
    }

    @Test("The page says where the map stands, what people can do with it, and how it looks")
    func options() async throws {
        try await expect("""
        <Map initialPosition=".region(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 52.52, longitude: 13.4), latitudinalMeters: 5000, longitudinalMeters: 5000))"
             interactionModes="[.pan, .zoom]" style="mapStyle(.hybrid(elevation: .realistic))"/>
        """) {
            Map(
                initialPosition: .region(MKCoordinateRegion(center: Self.berlin, latitudinalMeters: 5000, longitudinalMeters: 5000)),
                interactionModes: [.pan, .zoom]
            )
            .mapStyle(.hybrid(elevation: .realistic))
        }
    }

    @Test("A changed place moves its marker, and one that is not in the world takes only this marker away")
    func updates() async throws {
        let (host, engine, session) = try await open("<Map><Marker title='A' latitude='52.52' longitude='13.4'/><Marker title='B' latitude='48.14' longitude='11.58'/></Map>")
        var messages: [String] = []
        let observer = FyreDiagnostics.addObserver { messages.append($0.message) }
        defer { FyreDiagnostics.removeObserver(observer) }
        let window = HostedWindow(FyreView(session: session), size: Self.size)
        func places() -> [String] {
            (map(in: window)?.annotations ?? []).map { String(format: "%.1f %@", $0.coordinate.latitude, ($0.title ?? nil) ?? "") }.sorted()
        }
        #expect(await waitUntil { places() == ["48.1 B", "52.5 A"] }, "\(places())")
        let marker = try #require(node("Marker", in: session.store.root))
        host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: marker.id, name: "latitude", value: "50")])
        #expect(await waitUntil { places() == ["48.1 B", "50.0 A"] }, "\(places())")
        host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: marker.id, name: "latitude", value: "152")])
        #expect(await waitUntil { places() == ["48.1 B"] }, "\(places())")
        #expect(await waitUntil { messages.contains { $0.contains("There is no place at latitude 152") } }, "\(messages)")
        window.close()
        await engine.shutdown()
    }

    @Test("A `position` that the page changes moves the map, and the page hears where the user has moved it")
    func camera() async throws {
        func position(_ latitude: Double) -> String {
            ".region(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: \(latitude), longitude: 13.4), latitudinalMeters: 5000, longitudinalMeters: 5000))"
        }
        let told = Mutex<[String]>([])
        let (host, engine, session) = try await open("<Map position='\(position(52.5))' style='onMapCameraChange(perform: moved)'/>")
        host.onInput { _, _, event in if case .customEvent(_, "moved", let detail?, _) = event { told.withLock { $0.append(detail) } } }
        let window = HostedWindow(FyreView(session: session), size: Self.size)
        func latitude() -> Double { ((map(in: window)?.region.center.latitude ?? 0) * 10).rounded() / 10 }
        #expect(await waitUntil { latitude() == 52.5 }, "\(latitude())")
        let node = try #require(node("Map", in: session.store.root))
        host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: node.id, name: "position", value: position(48.1))])
        #expect(await waitUntil { latitude() == 48.1 }, "\(latitude())")
        let shown = try #require(map(in: window))
        shown.setRegion(MKCoordinateRegion(center: .init(latitude: 40.4, longitude: -3.7), latitudinalMeters: 5000, longitudinalMeters: 5000), animated: false)
        // As in a plain map, which tells of both moves, too: first where the page has put it, and then where the user has.
        #expect(await waitUntil { Array(told.withLock(\.self).compactMap(Self.latitude).suffix(2)) == [48.1, 40.4] }, "\(told.withLock(\.self))")
        // The page has not said anything new, so the map stays where the user has put it.
        #expect(latitude() == 40.4)
        window.close()
        await engine.shutdown()
    }

    /// The place in the middle of the map, by the event of `onMapCameraChange`.
    private static func latitude(in detail: String) -> Double? {
        struct Detail: Decodable {
            struct Region: Decodable {
                struct Place: Decodable { let latitude: Double }
                let center: Place
            }
            let region: Region
        }
        let latitude = try? JSONDecoder().decode(Detail.self, from: Data(detail.utf8)).region.center.latitude
        return latitude.map { ($0 * 10).rounded() / 10 }
    }

    @Test("What the user chooses comes to the page by its tag, and only the page changes the selection")
    func selection() async throws {
        let chosen = Mutex<[[String]]>([])
        let (host, engine, session) = try await open("""
        <Map selection=""><Marker title="A" latitude="52.52" longitude="13.4" style="tag('a')"/><Marker title="B" latitude="48.14" longitude="11.58" style="tag('b')"/></Map>
        """)
        host.onInput { _, _, event in
            if case .editControl(_, .selection(let values), _, _, _) = event { chosen.withLock { $0.append(values) } }
        }
        let window = HostedWindow(FyreView(session: session), size: Self.size)
        #expect(await waitUntil { map(in: window)?.annotations.count == 2 })
        let shown = try #require(map(in: window))
        shown.selectAnnotation(try #require(shown.annotations.first { ($0.title ?? nil) == "B" }), animated: false)
        #expect(await waitUntil { chosen.withLock(\.last) == ["b"] }, "\(chosen.withLock(\.self))")
        window.close()
        await engine.shutdown()
    }

    /// The controls that MapKit shows, and where. On an iPhone, only the button for the pitch is a view from the start.
    private func controls(in window: HostedWindow<some View>) -> [String] {
        func find(_ view: PlatformView) -> [String] {
            let name = String(describing: type(of: view))
            // The view around it all has the type of its content in its name.
            let isControl = !name.contains("<") && ["Compass", "Scale", "Pitch"].contains(where: name.contains)
            return isControl ? ["\(name) \(view.convert(view.bounds, to: nil)) \(view.isHidden)"] : view.subviews.flatMap(find)
        }
        #if os(macOS)
        return find(window.hosting).sorted()
        #else
        return find(window.hosting.view).sorted()
        #endif
    }

    @Test("A map has the controls that the page wants, where they stand in Swift")
    func controls() async throws {
        let stock = HostedWindow(VStack {
            Map { Marker("A", coordinate: Self.berlin) }.mapControls {
                MapCompass()
                MapPitchToggle()
                MapScaleView()
            }.mapControlVisibility(.visible)
        }, size: Self.size)
        _ = await contents(of: stock)
        let expected = await waitUntilStill { controls(in: stock) }
        stock.close()
        let (_, engine, session) = try await open("""
        <VStack>
            <Map style="mapControls(content: :controls); mapControlVisibility(.visible)">
                <Marker title="A" latitude="52.52" longitude="13.4"/>
                <MapCompass template="controls"/><MapPitchToggle template="controls"/><MapScaleView template="controls"/>
            </Map>
        </VStack>
        """)
        let window = HostedWindow(FyreView(session: session), size: Self.size)
        _ = await contents(of: window)
        #expect(await waitUntil { controls(in: window) == expected }, "\(controls(in: window)) instead of \(expected ?? [])")
        #if !os(tvOS)
        // A map on an Apple TV has none.
        #expect(expected?.isEmpty == false)
        #endif
        window.close()
        await engine.shutdown()
    }

    /// Asks for what a map would show, and shows none.
    private struct PartsView: View {
        let node: FyreNode
        let found: ([String]) -> Void
        @Environment(\.fyreContext) private var page

        var body: some View {
            let parts = page.content(of: node, as: AnyMapContent.self).map { String(reflecting: $0.content) }
            let _ = found(parts)
            Text("\(parts.count)")
        }
    }

    @Test("A circle that MapKit never finishes is left out. No map is here, because without that this test would never end")
    func endlessCircle() async throws {
        final class Count: Sendable { let value = Mutex(-1) }
        let count = Count()
        registry.registerView("Parts") { node in PartsView(node: node) { found in count.value.withLock { $0 = found.count } } }
        let (_, engine, session) = try await open("""
        <Parts><MapCircle latitude="52" longitude="13" radius="1e300"/><MapCircle latitude="52" longitude="13" radius="1000000"/></Parts>
        """)
        let window = HostedWindow(FyreView(session: session), size: Self.size)
        #expect(await waitUntil { count.value.withLock(\.self) == 1 }, "\(count.value.withLock(\.self))")
        window.close()
        await engine.shutdown()
    }

    // MARK: - Where the User Is

    /// Lets pages ask for the location, like `FyreLocation`. No test asks.
    private struct Location: FyreGeolocationCapability {
        let capabilityID = FyreCapabilityID.geolocation

        func requestCurrentPosition(highAccuracy: Bool, timeout: Duration?) async throws -> FyreGeolocationCoordinates {
            throw FyreCallError(.notReadable, "No test asks for the location.")
        }
    }

    @Test("Without `fyre.geolocation`, a position that follows the user is its fallback, however deep that is")
    func positionWithoutTheUser() {
        let berlin = MapCameraPosition.region(MKCoordinateRegion(center: Self.berlin, latitudinalMeters: 5000, longitudinalMeters: 5000))
        let position = MapCameraPosition.userLocation(followsHeading: true, fallback: .userLocation(fallback: berlin))
        #expect(position[showsUser: false] == berlin)
        #expect(position[showsUser: true] == position)
        #expect(berlin[showsUser: false] == berlin)
        #expect(MapCameraPosition.userLocation(fallback: .automatic)[showsUser: false] == .automatic)
    }

    @Test("A map has no button for the user's location by itself")
    func defaultControls() async throws {
        let (_, engine, session) = try await open("<Map><Marker title='A' latitude='52.52' longitude='13.4'/></Map>")
        let window = HostedWindow(FyreView(session: session), size: Self.size)
        _ = await contents(of: window)
        #expect(!hasLocationButton(window))
        window.close()
        await engine.shutdown()
    }

    /// Takes the room that is left, and says how much that is.
    private struct Rest: View {
        let width: (CGFloat) -> Void

        var body: some View { Color.red.onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width($0) } }
    }

    private final class Width: Sendable {
        let value = Mutex<CGFloat>(0)
        func callAsFunction() -> CGFloat { value.withLock(\.self) }
        func set(_ width: CGFloat) { value.withLock { $0 = width } }
    }

    /// These have no map, so they ask nobody for the location.
    @Test("What finds the user is there only with `fyre.geolocation`, and follows it when that comes and goes")
    func locationButton() async throws {
        let all = Width(), rest = Width(), page = Width()
        let empty = HostedWindow(HStack(spacing: 0) { Rest(width: all.set) }, size: Self.size)
        #expect(await waitUntil { all() > 0 })
        empty.close()
        let plain = HostedWindow(HStack(spacing: 0) { Rest(width: rest.set); MapUserLocationButton() }, size: Self.size)
        #expect(await waitUntil { rest() > 0 })
        plain.close()
        #if !os(tvOS)
        // An Apple TV has no such button.
        #expect(rest() < all())
        #endif

        registry.registerView("Rest") { _ in Rest(width: page.set) }
        let (_, engine, session) = try await open("<HStack spacing='0'><Rest/><MapUserLocationButton/></HStack>")
        let window = HostedWindow(FyreView(session: session), size: Self.size)
        #expect(await waitUntil { page() == all() }, "\(page())")
        registry.registerCapability(Location())
        #expect(await waitUntil { page() == rest() }, "\(page()) instead of \(rest())")
        registry.unregisterCapability(id: FyreCapabilityID.geolocation)
        #expect(await waitUntil { page() == all() }, "\(page())")
        window.close()
        await engine.shutdown()
    }

    @Test("`<UserAnnotation>` is on the map only with `fyre.geolocation`, and follows it when that comes and goes")
    func userAnnotation() async throws {
        final class Parts: Sendable { let value = Mutex<[String]>([]) }
        let parts = Parts()
        registry.registerView("Parts") { node in PartsView(node: node) { found in parts.value.withLock { $0 = found } } }
        let (_, engine, session) = try await open("<Parts><UserAnnotation/><UserAnnotation><Text>Me</Text></UserAnnotation></Parts>")
        func users() -> Int { parts.value.withLock(\.self).filter { $0.contains("UserAnnotation") }.count }
        let window = HostedWindow(FyreView(session: session), size: Self.size)
        #expect(await waitUntil { parts.value.withLock(\.count) == 2 })
        #expect(users() == 0)
        registry.registerCapability(Location())
        #expect(await waitUntil { users() == 2 }, "\(parts.value.withLock(\.self))")
        registry.unregisterCapability(id: FyreCapabilityID.geolocation)
        #expect(await waitUntil { users() == 0 }, "\(parts.value.withLock(\.self))")
        window.close()
        await engine.shutdown()
    }

    private static func following(_ latitude: Double) -> String {
        ".userLocation(followsHeading: true, fallback: .region(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: \(latitude), longitude: 13.4), "
            + "latitudinalMeters: 5000, longitudinalMeters: 5000)))"
    }

    @Test("Without `fyre.geolocation`, MapKit is never asked for the user, also not when a script wants that later, and the author reads why once")
    func mapWithoutTheUser() async throws {
        let (host, engine, session) = try await open("""
        <Map position="\(Self.following(52.5))" style="mapControls(content: :controls)">
            <UserAnnotation/><Marker title="A" latitude="52.52" longitude="13.4"/><MapUserLocationButton template="controls"/>
        </Map>
        """)
        var messages: [String] = []
        let observer = FyreDiagnostics.addObserver { messages.append($0.message) }
        defer { FyreDiagnostics.removeObserver(observer) }
        let window = HostedWindow(FyreView(session: session), size: Self.size)
        func latitude() -> Double { ((map(in: window)?.region.center.latitude ?? 0) * 10).rounded() / 10 }
        #expect(await waitUntil { latitude() == 52.5 && map(in: window)?.annotations.count == 1 }, "\(latitude())")
        let shown = try #require(map(in: window))
        #expect(!shown.showsUserLocation)
        let node = try #require(node("Map", in: session.store.root))
        host.emitOps(tabID: session.id, ops: [.setAttribute(nodeID: node.id, name: "position", value: Self.following(48.1))])
        #expect(await waitUntil { latitude() == 48.1 }, "\(latitude())")
        #expect(!shown.showsUserLocation && shown.annotations.count == 1 && !hasLocationButton(window))
        #expect(messages.filter { $0.contains("does not show where the user is") }.count == 1, "\(messages)")
        window.close()
        await engine.shutdown()
    }

    #if !os(macOS)
    /// Not on a Mac: there, MapKit itself asks for the permission, and somebody may be working on it. The tests above say the same without a map.
    @Test("With `fyre.geolocation`, a map shows the user, until the capability goes")
    func mapWithTheUser() async throws {
        registry.registerCapability(Location())
        let (_, engine, session) = try await open("<Map position='\(Self.following(52.5))'><UserAnnotation/></Map>")
        let window = HostedWindow(FyreView(session: session), size: Self.size)
        #expect(await waitUntil { map(in: window)?.showsUserLocation == true })
        let shown = try #require(map(in: window))
        registry.unregisterCapability(id: FyreCapabilityID.geolocation)
        #expect(await waitUntil { !shown.showsUserLocation && (shown.region.center.latitude * 10).rounded() == 525 }, "\(shown.region)")
        registry.registerCapability(Location())
        #expect(await waitUntil { shown.showsUserLocation })
        window.close()
        await engine.shutdown()
    }
    #endif

    /// MapKit ends the app over each of these. A page must not be able to do that. Each has run in a process with limits of its own before it came here.
    @Test("No page can end the app", arguments: [
        "<Map><MapPolyline coordinates='[]' contourStyle='geodesic'/></Map>",
        "<Map initialPosition='.camera(MapCamera(centerCoordinate: CLLocationCoordinate2D(latitude: 91, longitude: 0), distance: 1000))'/>",
        "<Map initialPosition='.camera(MapCamera(centerCoordinate: CLLocationCoordinate2D(latitude: 0, longitude: 500), distance: 1000))'/>",
        "<Map initialPosition='.region(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 1e300, longitude: 0), latitudinalMeters: -5, longitudinalMeters: 1e300))'/>",
        "<Map><Marker title='A' latitude='1e300' longitude='1e300'/></Map>", "<Map style='frame(width: 9000, height: 100)'/>",
    ])
    func survives(page: String) async throws {
        let (_, engine, session) = try await open(page)
        let window = HostedWindow(FyreView(session: session), size: Self.size)
        #expect(await waitUntil { map(in: window) != nil })
        _ = await contents(of: window)
        window.close()
        await engine.shutdown()
    }

    /// A larger map can end the app: some chips take no side with more than 8,192 pixels.
    @Test("A map that is larger than a map can be gets as much as it can have, and the author reads that", arguments: [
        (CGSize(width: 320.5, height: 240), EdgeInsets(), 2, CGSize(width: 320.5, height: 240)),
        (CGSize(width: 9000, height: 200), EdgeInsets(), 2, CGSize(width: 4096, height: 200)),
        (CGSize(width: 9000, height: 200), EdgeInsets(), 1, CGSize(width: 8192, height: 200)),
        (CGSize(width: 100_000, height: 100_000), EdgeInsets(), 2, CGSize(width: 2880, height: 2880)),
        // A map also covers the safe area next to it.
        (CGSize(width: 440, height: 4090), EdgeInsets(top: 62, leading: 0, bottom: 34, trailing: 0), 2, CGSize(width: 440, height: 4000)),
    ])
    func limits(place: CGSize, insets: EdgeInsets, scale: CGFloat, size: CGSize) {
        #expect(MapSizeLimit.size(in: place, insets: insets, scale: scale) == size)
    }

    private func node(_ name: String, in root: FyreNode?) -> FyreNode? {
        guard let root else { return nil }
        return root.tagName == name ? root : root.children.lazy.compactMap { node(name, in: $0) }.first
    }
}
#endif
