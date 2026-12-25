//
//  RealityView.swift
//  FyreSwiftUI
//

#if !os(watchOS)
import Foundation
import RealityKit
import SwiftUI
import FyreBridge

#if os(visionOS)
private typealias SceneContent = RealityViewContent
#else
@available(tvOS 26.0, *)
private typealias SceneContent = RealityViewCameraContent
#endif

/// Declarative 3D entity specification derived from child VML elements inside `<RealityView>`.
private struct FyreSpatialEntitySpec: Equatable, Sendable {
    enum GeometryKind: Equatable, Sendable {
        case box(width: Float, height: Float, depth: Float, cornerRadius: Float)
        case sphere(radius: Float)
        case cylinder(height: Float, radius: Float)
        case cone(height: Float, radius: Float)
        case text3D(text: String, depth: Float, fontSize: Float)
    }

    let nodeID: FyreNodeID
    let geometry: GeometryKind
    let red: CGFloat
    let green: CGFloat
    let blue: CGFloat
    let alpha: CGFloat
    let metallic: Bool
    let roughness: Float
    let position: SIMD3<Float>
    let rotationDegrees: SIMD3<Float>
    let scale: SIMD3<Float>
    let interactive: Bool
    let isDisabled: Bool
    let accessibility: FyreAccessibilitySpec

    /// What VoiceOver calls the shape. A text says what it is.
    var label: String? {
        if case let .text3D(text, _, _) = geometry { return accessibility.label ?? text }
        return accessibility.label
    }

    /// UIKit has no value for a state between on and off.
    var value: LocalizedStringResource? {
        switch accessibility.toggleState {
        case "true": "1"
        case "false": "0"
        // RealityKit speaks the language of the process, and not that of a page.
        default: accessibility.resolvedValue(in: .current)
        }
    }

    #if !os(macOS)
    var traits: UIAccessibilityTraits {
        var traits: UIAccessibilityTraits = switch accessibility.role {
        case "button", "menuitem", "tab": .button
        case "link": .link
        case "heading": .header
        case "img", "image": .image
        case "checkbox", "switch", "radio": .toggleButton
        default: []
        }
        if accessibility.selected == true { traits.insert(.selected) }
        if isDisabled { traits.insert(.notEnabled) }
        return traits
    }
    #endif

    var materialNeedsRebuildComparisonKey: MaterialKey {
        MaterialKey(red: red, green: green, blue: blue, alpha: alpha, metallic: metallic, roughness: roughness)
    }

    struct MaterialKey: Equatable, Sendable {
        let red: CGFloat
        let green: CGFloat
        let blue: CGFloat
        let alpha: CGFloat
        let metallic: Bool
        let roughness: Float
    }
}

/// RealityKit component storing the last applied ``FyreSpatialEntitySpec`` on a managed entity
/// so `RealityView` updates diff transforms, meshes, and materials without mutating SwiftUI state.
private struct FyreSpatialSpecComponent: Component {
    var spec: FyreSpatialEntitySpec
}

/// Renders declarative 3D RealityKit scenes directly from VML child shape primitives.
///
/// ## Supported 3D Child Elements
/// * `<Box width="0.16" height="0.16" depth="0.16" cornerRadius="0.02" color="#38BDF8" metallic="true" roughness="0.2" x="0" y="0" z="0" rotationX="0" rotationY="30" rotationZ="0" scale="1" />`
/// * `<Sphere radius="0.09" color="#A855F7" ... />`
/// * `<Cylinder height="0.18" radius="0.05" color="#F97316" ... />`
/// * `<Cone height="0.18" radius="0.07" color="#22C55E" ... />`
/// * `<Text3D text="Fyre" depth="0.012" fontSize="0.045" color="#FFFFFF" ... />`
///
/// ## Templates
/// * `phase.empty` - Shown until the scene is there.
///
/// A tap or click on any interactive child entity dispatches `FyreTabSession.activate(_:)` for that
/// child element's `FyreNodeID`. Apple TV has no way to point at an entity.
@available(tvOS 26.0, *)
@MainActor
struct RealityView: View {
    let node: FyreNode

    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    /// The shape that VoiceOver has just activated.
    @State private var activatedEntity: String?

    private var activeSession: FyreTabSession? {
        session ?? fyreContext.session
    }

    private var childEntityNodes: [(node: FyreNode, spec: FyreSpatialEntitySpec)] {
        var collected: [(FyreNode, FyreSpatialEntitySpec)] = []
        collectEntities(from: node.nonTemplateChildren(), into: &collected)
        return collected
    }

    var body: some View {
        let entries = childEntityNodes
        let specs = entries.map(\.spec)
        let nodesByID = Dictionary(uniqueKeysWithValues: entries.map { ($0.node.id, $0.node) })

        scene(of: specs)
        #if !os(tvOS)
        .gesture(
            SpatialTapGesture()
                .targetedToAnyEntity()
                .onEnded { value in
                    activate(value.entity.name, in: nodesByID)
                }
        )
        #endif
        .onEveryChange(of: activatedEntity) { _, name in
            guard let name else { return }
            activate(name, in: nodesByID)
            activatedEntity = nil
        }
    }

    @ViewBuilder
    private func scene(of specs: [FyreSpatialEntitySpec]) -> some View {
        let make: @MainActor @Sendable (inout SceneContent) async -> Void = { content in
            Self.syncEntities(specs: specs, in: &content)
            _ = content.subscribe(to: AccessibilityEvents.Activate.self) { event in
                activatedEntity = event.entity.name
            }
        }
        let update: @MainActor (inout SceneContent) -> Void = { content in
            Self.syncEntities(specs: specs, in: &content)
        }
        if node.hasTemplate("phase.empty") {
            RealityKit.RealityView(make: make, update: update) {
                node.childrenViews(in: "phase.empty")
            }
        } else {
            RealityKit.RealityView(make: make, update: update)
        }
    }

    private func activate(_ entityName: String, in nodesByID: [FyreNodeID: FyreNode]) {
        guard let rawID = FyreNodeID(entityName), let targetNode = nodesByID[rawID] else { return }
        FyreControlHelpers.activate(
            targetNode,
            session: activeSession,
            fyreContext: fyreContext,
            isFrozenSnapshot: isFrozenSnapshot
        )
    }

    private func collectEntities(
        from children: [FyreNode],
        into output: inout [(FyreNode, FyreSpatialEntitySpec)]
    ) {
        for child in children {
            guard child.kind == .element else { continue }
            if child.isGroup {
                collectEntities(from: child.shownChildren, into: &output)
                continue
            }
            if let spec = Self.makeSpec(for: child) {
                output.append((child, spec))
            }
        }
    }

    private static func makeSpec(for child: FyreNode) -> FyreSpatialEntitySpec? {
        let geometry: FyreSpatialEntitySpec.GeometryKind
        switch child.tagName {
        case "Box":
            let size = clampedPositiveFloat(child.attributeValue(for: "size"), default: 0.14)
            let w = clampedPositiveFloat(child.attributeValue(for: "width"), default: size)
            let h = clampedPositiveFloat(child.attributeValue(for: "height"), default: size)
            let d = clampedPositiveFloat(child.attributeValue(for: "depth"), default: size)
            let maxCorner = min(w, min(h, d)) * 0.45
            let rawCorner = clampedFloat(child.attributeValue(for: "cornerRadius"), default: 0.012, min: 0, max: maxCorner)
            geometry = .box(width: w, height: h, depth: d, cornerRadius: rawCorner)

        case "Sphere":
            let r = clampedPositiveFloat(child.attributeValue(for: "radius"), default: 0.08)
            geometry = .sphere(radius: r)

        case "Cylinder":
            let h = clampedPositiveFloat(child.attributeValue(for: "height"), default: 0.16)
            let r = clampedPositiveFloat(child.attributeValue(for: "radius"), default: 0.055)
            geometry = .cylinder(height: h, radius: r)

        case "Cone":
            let h = clampedPositiveFloat(child.attributeValue(for: "height"), default: 0.16)
            let r = clampedPositiveFloat(child.attributeValue(for: "radius"), default: 0.07)
            geometry = .cone(height: h, radius: r)

        case "Text3D":
            let attrText = child.attributeValue(for: "text")
            let childText = TextView.normalizeTextSegment(
                child.children.filter { $0.kind == .text }.map(\.textValue).joined()
            )
            let resolvedText = (attrText?.isEmpty == false ? attrText! : childText)
            let safeText = resolvedText.isEmpty ? "Fyre" : String(resolvedText.prefix(64))
            let depth = clampedFloat(child.attributeValue(for: "depth"), default: 0.012, min: 0.002, max: 0.25)
            let fontSize = clampedFloat(child.attributeValue(for: "fontSize"), default: 0.045, min: 0.01, max: 0.5)
            geometry = .text3D(text: safeText, depth: depth, fontSize: fontSize)

        default:
            return nil
        }

        let rgba = child.attributeValue(for: "color").flatMap { FyreCSSColor.parseRGBA(from: $0) }
            ?? (r: 0.22, g: 0.74, b: 0.97, a: 1.0)
        let metallic = child.explicitBool(for: "metallic") ?? false
        let roughness = clampedFloat(child.attributeValue(for: "roughness"), default: 0.28, min: 0.0, max: 1.0)

        let px = clampedFloat(child.attributeValue(for: "x"), default: 0, min: -20, max: 20)
        let py = clampedFloat(child.attributeValue(for: "y"), default: 0, min: -20, max: 20)
        let pz = clampedFloat(child.attributeValue(for: "z"), default: 0, min: -20, max: 20)

        let rx = clampedFloat(child.attributeValue(for: "rotationX"), default: 0, min: -3600, max: 3600)
        let ry = clampedFloat(child.attributeValue(for: "rotationY"), default: 0, min: -3600, max: 3600)
        let rz = clampedFloat(child.attributeValue(for: "rotationZ"), default: 0, min: -3600, max: 3600)

        let uniformScale = clampedFloat(child.attributeValue(for: "scale"), default: 1.0, min: 0.01, max: 10.0)
        let sx = clampedFloat(child.attributeValue(for: "scaleX"), default: uniformScale, min: 0.01, max: 10.0)
        let sy = clampedFloat(child.attributeValue(for: "scaleY"), default: uniformScale, min: 0.01, max: 10.0)
        let sz = clampedFloat(child.attributeValue(for: "scaleZ"), default: uniformScale, min: 0.01, max: 10.0)

        let interactive = (child.explicitBool(for: "interactive") ?? true) && !child.isDisabled

        return FyreSpatialEntitySpec(
            nodeID: child.id,
            geometry: geometry,
            red: rgba.r,
            green: rgba.g,
            blue: rgba.b,
            alpha: rgba.a,
            metallic: metallic,
            roughness: roughness,
            position: SIMD3<Float>(px, py, pz),
            rotationDegrees: SIMD3<Float>(rx, ry, rz),
            scale: SIMD3<Float>(sx, sy, sz),
            interactive: interactive,
            isDisabled: child.isDisabled,
            accessibility: child.accessibilitySpec
        )
    }

    private static func syncEntities(specs: [FyreSpatialEntitySpec], in content: inout SceneContent) {
        var existingByName: [String: ModelEntity] = [:]
        for entity in content.entities {
            if let modelEntity = entity as? ModelEntity {
                existingByName[modelEntity.name] = modelEntity
            }
        }

        let desiredNames = Set(specs.map { String($0.nodeID) })

        for (name, entity) in existingByName where !desiredNames.contains(name) {
            content.remove(entity)
        }

        for spec in specs {
            let key = String(spec.nodeID)
            if let existing = existingByName[key] {
                let previous = existing.components[FyreSpatialSpecComponent.self]?.spec
                if previous != spec {
                    updateModelEntity(existing, from: previous, to: spec)
                }
            } else {
                let entity = makeModelEntity(for: spec)
                content.add(entity)
            }
        }
    }

    private static func makeModelEntity(for spec: FyreSpatialEntitySpec) -> ModelEntity {
        let mesh = generateMesh(for: spec.geometry)
        let material = makeMaterial(for: spec)
        let entity = ModelEntity(mesh: mesh, materials: [material])
        entity.name = String(spec.nodeID)
        applyTransform(spec, to: entity)
        configureInteraction(spec, on: entity, regenerateCollision: true)
        entity.components.set(accessibilityComponent(for: spec))
        entity.components.set(FyreSpatialSpecComponent(spec: spec))
        return entity
    }

    private static func updateModelEntity(
        _ entity: ModelEntity,
        from previous: FyreSpatialEntitySpec?,
        to spec: FyreSpatialEntitySpec
    ) {
        let geometryChanged = previous?.geometry != spec.geometry
        let materialChanged = previous?.materialNeedsRebuildComparisonKey != spec.materialNeedsRebuildComparisonKey

        if geometryChanged || materialChanged {
            let mesh = geometryChanged
                ? generateMesh(for: spec.geometry)
                : (entity.model?.mesh ?? generateMesh(for: spec.geometry))
            let material = makeMaterial(for: spec)
            entity.model = ModelComponent(mesh: mesh, materials: [material])
        }

        applyTransform(spec, to: entity)
        configureInteraction(spec, on: entity, regenerateCollision: geometryChanged || previous?.interactive != spec.interactive)
        entity.components.set(accessibilityComponent(for: spec))
        entity.components.set(FyreSpatialSpecComponent(spec: spec))
    }

    private static func applyTransform(_ spec: FyreSpatialEntitySpec, to entity: ModelEntity) {
        entity.position = spec.position
        let rad = spec.rotationDegrees * (.pi / 180.0)
        let qx = simd_quatf(angle: rad.x, axis: SIMD3<Float>(1, 0, 0))
        let qy = simd_quatf(angle: rad.y, axis: SIMD3<Float>(0, 1, 0))
        let qz = simd_quatf(angle: rad.z, axis: SIMD3<Float>(0, 0, 1))
        entity.orientation = qy * qx * qz
        entity.scale = spec.scale
    }

    private static func configureInteraction(
        _ spec: FyreSpatialEntitySpec,
        on entity: ModelEntity,
        regenerateCollision: Bool
    ) {
        if spec.interactive {
            if entity.components[InputTargetComponent.self] == nil {
                entity.components.set(InputTargetComponent())
            }
            if regenerateCollision {
                entity.generateCollisionShapes(recursive: false)
            }
        } else {
            entity.components.remove(InputTargetComponent.self)
            entity.components.remove(CollisionComponent.self)
        }
    }

    private static func accessibilityComponent(for spec: FyreSpatialEntitySpec) -> AccessibilityComponent {
        var component = AccessibilityComponent()
        component.isAccessibilityElement = spec.label != nil && spec.accessibility.hidden != true
        component.label = spec.label.map { "\($0)" }
        component.value = spec.value
        #if !os(macOS)
        component.traits = spec.traits
        #endif
        component.systemActions = spec.interactive ? .activate : []
        return component
    }

    private static func generateMesh(for geometry: FyreSpatialEntitySpec.GeometryKind) -> MeshResource {
        switch geometry {
        case let .box(width, height, depth, cornerRadius):
            return .generateBox(size: SIMD3<Float>(width, height, depth), cornerRadius: cornerRadius)
        case let .sphere(radius):
            return .generateSphere(radius: radius)
        case let .cylinder(height, radius):
            return .generateCylinder(height: height, radius: radius)
        case let .cone(height, radius):
            return .generateCone(height: height, radius: radius)
        case let .text3D(text, depth, fontSize):
            return .generateText(
                text,
                extrusionDepth: depth,
                font: .systemFont(ofSize: CGFloat(fontSize), weight: .bold),
                containerFrame: .zero,
                alignment: .center,
                lineBreakMode: .byTruncatingTail
            )
        }
    }

    private static func makeMaterial(for spec: FyreSpatialEntitySpec) -> SimpleMaterial {
        let color = SimpleMaterial.Color(red: spec.red, green: spec.green, blue: spec.blue, alpha: spec.alpha)
        return SimpleMaterial(
            color: color,
            roughness: .float(spec.roughness),
            isMetallic: spec.metallic
        )
    }

    private static func clampedPositiveFloat(_ raw: String?, default fallback: Float) -> Float {
        clampedFloat(raw, default: fallback, min: 0.005, max: 5.0)
    }

    private static func clampedFloat(
        _ raw: String?,
        default fallback: Float,
        min lower: Float,
        max upper: Float
    ) -> Float {
        guard let value = FyreNumberParsing.parseDouble(raw) else { return fallback }
        let f = Float(value)
        guard f.isFinite else { return fallback }
        return Swift.min(Swift.max(f, lower), upper)
    }
}

#if os(visionOS)
/// Loads and displays a 3D USDZ / Reality asset asynchronously on visionOS.
///
/// ## Attributes
/// * `url` / `src` - Address of a `.usdz` or `.reality` file of up to 200 MB. It has the same rules as that of an image.
/// * `named` - Asset name in the app bundle.
///
/// ## Templates
/// * `phase.empty` (or `placeholder`) - Shown while loading.
/// * `phase.failure` - Shown if loading fails.
@MainActor
struct Model3D: View {
    let node: FyreNode

    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext

    private static let detachedLoader = FyreModelLoader()

    private var activeSession: FyreTabSession? {
        session ?? fyreContext.session
    }

    private var emptySlotName: String? {
        if node.hasTemplate("phase.empty") { return "phase.empty" }
        if node.hasTemplate("placeholder") { return "placeholder" }
        return nil
    }

    private var hasFailureSlot: Bool {
        node.hasTemplate("phase.failure")
    }

    var body: some View {
        let named = node.attributeValue(for: "named")?.trimmingCharacters(in: .whitespacesAndNewlines)
        let page = FyreControlHelpers.pageURL(of: node, in: activeSession)
        let context = activeSession?.imageContext ?? .image
        if let url = node.safeURL(for: "url", relativeTo: page, context: context, session: activeSession)
            ?? node.safeURL(for: "src", relativeTo: page, context: context, session: activeSession)
        {
            DownloadedModel3D(
                url: url,
                page: page,
                pageStart: FyreControlHelpers.files(of: node, in: activeSession)?.start,
                loader: activeSession?.engine.modelLoader ?? Self.detachedLoader,
                onFailure: { report($0, of: url) },
                content: renderPhase
            )
            .id(FyreDownload(url, for: page))
        } else if let named, !named.isEmpty {
            RealityKit.Model3D(named: named) { phase in
                renderPhase(phase)
            }
        } else {
            failureFallbackView
                .onAppear {
                    FyreDiagnostics.emit(
                        code: .attr001,
                        message: "<Model3D> requires either a valid 'url' or 'named' attribute.",
                        hint: "Provide url=\"https://.../model.usdz\" or named=\"BundleModel\" on <Model3D>.",
                        node: node,
                        session: activeSession,
                        dedupeKey: "model3d-missing-source:\(node.id)",
                        deferSessionRecord: true
                    )
                }
        }
    }

    private func report(_ error: any Error, of url: URL) {
        guard error as? FyreImageLoadError == .refusedAddress else { return }
        FyreDiagnostics.emit(
            code: .attr001,
            message: "Refused to load a model from \(url.absoluteString).",
            hint: "A model has an https address outside of the user's network, also after a redirect.",
            address: url,
            node: node,
            session: activeSession,
            dedupeKey: "model3d-url:\(node.id):\(url.absoluteString)"
        )
    }

    @ViewBuilder
    private func renderPhase(_ phase: Model3DPhase) -> some View {
        switch phase {
        case .empty:
            if let emptySlotName {
                node.childrenViews(in: emptySlotName, default: false)
            } else {
                SwiftUI.ProgressView()
            }
        case .success(let resolvedModel):
            resolvedModel
                .resizable()
                .scaledToFit()
        case .failure:
            failureFallbackView
        @unknown default:
            SwiftUI.EmptyView()
        }
    }

    @ViewBuilder
    private var failureFallbackView: some View {
        if hasFailureSlot {
            node.childrenViews(in: "phase.failure", default: false)
        } else {
            SwiftUI.Image(systemName: "cube.transparent")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
        }
    }
}

/// Shows a model as soon as the client has its file. Each page asks for it again, and shows the one from before until then.
@MainActor
private struct DownloadedModel3D<Content: View>: View {
    let url: URL
    let page: URL?
    let pageStart: ContinuousClock.Instant?
    let loader: FyreModelLoader
    let onFailure: (any Error) -> Void
    @ViewBuilder let content: (Model3DPhase) -> Content

    @State private var answer: (pageStart: ContinuousClock.Instant?, result: Result<FyreModel, any Error>)?
    /// The last model that RealityKit has opened, or could not open.
    @State private var opened: FyreModel?

    /// The model from this address. The loader knows whether it can also be one that is older than the page.
    private var model: FyreModel? {
        if let answer, answer.pageStart == pageStart, case .success(let model) = answer.result { return model }
        return loader.modelInUse(from: url, for: page, since: pageStart)
    }

    /// The model, and until RealityKit has opened it also the one before.
    private var models: [FyreModel] {
        guard let model else { return [] }
        return [opened === model ? nil : opened, model].compactMap(\.self)
    }

    private var error: (any Error)? {
        if let answer, answer.pageStart == pageStart, case .failure(let error) = answer.result { error } else { nil }
    }

    var body: some View {
        SwiftUI.ZStack {
            if let error {
                content(.failure(error))
            } else {
                if model == nil || opened == nil {
                    // The same view waits for the file and for RealityKit.
                    content(.empty)
                }
                ForEach(models, id: \.file) { model in
                    RealityKit.Model3D(url: model.file) { phase in
                        if case .empty = phase {
                            SwiftUI.EmptyView()
                        } else {
                            content(phase).onAppear { opened = model }
                        }
                    }
                }
            }
        }
        .task(every: pageStart) { await load() }
    }

    private func load() async {
        // The view has only been away.
        if let answer, answer.pageStart == pageStart, case .success = answer.result { return }
        // The one before does not come back while RealityKit opens the new one.
        if model == nil { opened = nil }
        do {
            let model = try await loader.loadModel(from: url, for: page, since: pageStart)
            guard !Task.isCancelled else { return }
            answer = (pageStart, .success(model))
        } catch {
            guard !Task.isCancelled, error.isAnswer || model == nil else { return }
            answer = (pageStart, .failure(error))
            opened = nil
            onFailure(error)
        }
    }
}
#endif
#endif
