import SwiftUI

// MARK: - GestureMask

extension GestureMask: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        if let single = Self.parseSingle(syntax) {
            self = single
            return
        }

        if case .array(let elements) = syntax {
            var combined = GestureMask()
            for element in elements {
                guard let mask = Self.parseSingle(element) else {
                    return nil
                }
                combined.formUnion(mask)
            }
            self = combined
            return
        }

        return nil
    }

    private static func parseSingle(_ syntax: ModifierExpr) -> GestureMask? {
        guard let name = syntax.memberName(allowingBase: "GestureMask") else {
            return nil
        }

        switch name {
        case "all":
            return .all
        case "gesture":
            return .gesture
        case "subviews":
            return .subviews
        case "none":
            return GestureMask.none
        default:
            return nil
        }
    }
}

// MARK: - ParsedCoordinateSpace

/// Where a gesture counts its points from: `.local`, `.global`, `.named("name")`, or the closest `.scrollView`, which can have
/// an `axis`.
enum ParsedCoordinateSpace: Sendable, Equatable, CoordinateSpaceProtocol {
    case local
    case global
    case named(String)
    case scrollView(Axis?)
    #if os(visionOS)
    case immersiveSpace
    #endif

    /// Convert to SwiftUI's CoordinateSpace for use with gestures.
    var coordinateSpace: CoordinateSpace {
        switch self {
        case .local: .local
        case .global: .global
        case .named(let name): .named(name)
        case .scrollView(let axis?): NamedCoordinateSpace.scrollView(axis: axis).coordinateSpace
        case .scrollView(nil): NamedCoordinateSpace.scrollView.coordinateSpace
        #if os(visionOS)
        case .immersiveSpace: NamedCoordinateSpace.immersiveSpace.coordinateSpace
        #endif
        }
    }
}

extension ParsedCoordinateSpace: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        let types = ["CoordinateSpace", "NamedCoordinateSpace"]
        switch syntax.memberName(allowingBases: types) {
        case "local": self = .local
        case "global": self = .global
        case "scrollView": self = .scrollView(nil)
        #if os(visionOS)
        case "immersiveSpace": self = .immersiveSpace
        #endif
        default:
            guard let call = syntax.callValue, call.arguments.count == 1, let argument = call.arguments.first else { return nil }
            switch (call.callee.memberName(allowingBases: types), argument.label) {
            case ("named", nil):
                guard let name = String(syntax: argument.expression) else { return nil }
                self = .named(name)
            case ("scrollView", "axis"):
                guard let axis = Axis(syntax: argument.expression) else { return nil }
                self = .scrollView(axis)
            default: return nil
            }
        }
    }
}

// MARK: - GestureInputKinds

@available(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *)
extension GestureInputKinds: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        if case .array(let elements) = syntax {
            var kinds: GestureInputKinds = []
            for element in elements {
                guard let kind = GestureInputKinds(syntax: element) else { return nil }
                kinds.formUnion(kind)
            }
            self = kinds
            return
        }
        switch syntax.memberName(allowingBase: "GestureInputKinds") {
        case "directTouch": self = .directTouch
        case "indirectTouch": self = .indirectTouch
        case "pencil": self = .pencil
        case "pointer": self = .pointer
        case "all": self = .all
        default: return nil
        }
    }
}

extension ModifierCall {
    /// The raw value of the `GestureInputKinds` in `inputKinds:`, which OS 27 has.
    func inputKinds(modifier: String) throws -> Int8? {
        guard argument(named: "inputKinds") != nil else { return nil }
        guard #available(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *) else {
            throw ModifierParseError.invalidArgumentValue(modifier: modifier, argument: "inputKinds", reason: "needs OS 27")
        }
        return try parseDefaultArgument(named: "inputKinds", default: GestureInputKinds.all, modifier: modifier).rawValue
    }
}

// MARK: - ParsedGesture

/// A fully parsed gesture including base type, composition, and callback event names.
/// Can be converted to `AnyGesture<Void>` for application to views.
struct ParsedGesture: Sendable {
    /// The base gesture type with its parameters.
    let base: BaseGesture

    /// Event name to dispatch on gesture change (for continuous gestures). Without a name, it sends nothing.
    let onChanged: String?

    /// Event name to dispatch on gesture end. Without a name, it sends nothing.
    let onEnded: String?

    /// Base gesture types.
    indirect enum BaseGesture: Sendable {
        case drag(minimumDistance: CGFloat, coordinateSpace: ParsedCoordinateSpace)
        case magnification(minimumScaleDelta: CGFloat)
        case rotation(minimumAngleDelta: Angle)
        case longPress(minimumDuration: Double, maximumDistance: CGFloat)
        case tap(count: Int)

        // Composed gestures
        case sequenced(first: ParsedGesture, second: ParsedGesture)
        case simultaneous(first: ParsedGesture, second: ParsedGesture)
        case exclusive(first: ParsedGesture, second: ParsedGesture)
    }

    init(base: BaseGesture, onChanged: String? = nil, onEnded: String? = nil) {
        self.base = base
        self.onChanged = onChanged
        self.onEnded = onEnded
    }
}

extension ParsedGesture: SyntaxConvertible {
    /// Throws for the first `onChanged` or `onEnded` in a gesture that has a name the page
    /// cannot use, so that the warning can say why.
    static func checkCallbackNames(in expr: ModifierExpr, modifier: String) throws {
        guard case .call(let call) = expr else { return }
        if case .member(let base, let method) = call.callee {
            if method == "onChanged" || method == "onEnded", let argument = call.unlabeledArgument(at: 0) {
                _ = try FyreEventName(argument, modifier: modifier)
            }
            for argument in call.arguments {
                try checkCallbackNames(in: argument.expression, modifier: modifier)
            }
            if let base {
                try checkCallbackNames(in: base, modifier: modifier)
            }
        }
    }

    private enum CompositionKind {
        case sequenced
        case simultaneous
        case exclusive
    }

    private enum ParseStep {
        case parse(ModifierExpr)
        case compose(CompositionKind)
        case callBack(onChanged: String?, onEnded: String?)
    }

    init?(syntax: ModifierExpr) {
        // Iteratively parse composed gesture trees using an explicit work stack (zero recursion).
        let maxNodes = 64
        var processedNodes = 0
        var workStack: [ParseStep] = [.parse(syntax)]
        var valueStack: [ParsedGesture] = []

        while let step = workStack.popLast() {
            switch step {
            case .compose(let kind):
                guard valueStack.count >= 2 else { return nil }
                let second = valueStack.removeLast()
                let first = valueStack.removeLast()
                switch kind {
                case .sequenced:
                    valueStack.append(ParsedGesture(base: .sequenced(first: first, second: second)))
                case .simultaneous:
                    valueStack.append(ParsedGesture(base: .simultaneous(first: first, second: second)))
                case .exclusive:
                    valueStack.append(ParsedGesture(base: .exclusive(first: first, second: second)))
                }

            case let .callBack(onChanged, onEnded):
                guard let gesture = valueStack.popLast() else { return nil }
                valueStack.append(ParsedGesture(
                    base: gesture.base,
                    onChanged: gesture.onChanged ?? onChanged,
                    onEnded: gesture.onEnded ?? onEnded
                ))

            case .parse(let expr):
                processedNodes += 1
                guard processedNodes <= maxNodes,
                      case .call(let call) = expr else {
                    return nil
                }

                // Check if this is a composed gesture (method call on another gesture)
                if case .member(let baseExpr?, let methodName) = call.callee {
                    if methodName == "onChanged" || methodName == "onEnded" {
                        guard call.arguments.count == 1,
                              let argument = call.unlabeledArgument(at: 0),
                              let name = FyreEventName(syntax: argument.expression)?.rawValue else {
                            return nil
                        }
                        let isEnd = methodName == "onEnded"
                        workStack.append(.callBack(onChanged: isEnd ? nil : name, onEnded: isEnd ? name : nil))
                        workStack.append(.parse(baseExpr))
                        continue
                    }

                    let kind: CompositionKind
                    let secondExpr: ModifierExpr

                    switch methodName {
                    case "sequenced":
                        guard call.arguments.count == 1,
                              let beforeArg = call.argument(named: "before") else { return nil }
                        kind = .sequenced
                        secondExpr = beforeArg.expression
                    case "simultaneously":
                        guard call.arguments.count == 1,
                              let withArg = call.argument(named: "with") else { return nil }
                        kind = .simultaneous
                        secondExpr = withArg.expression
                    case "exclusively":
                        guard call.arguments.count == 1,
                              let beforeArg = call.argument(named: "before") else { return nil }
                        kind = .exclusive
                        secondExpr = beforeArg.expression
                    default:
                        return nil
                    }

                    // Push in reverse order so LIFO evaluates `first`, then `second`, then `.compose(kind)`.
                    workStack.append(.compose(kind))
                    workStack.append(.parse(secondExpr))
                    workStack.append(.parse(baseExpr))
                    continue
                }

                guard let simple = Self.parseSimpleGesture(call) else {
                    return nil
                }
                valueStack.append(ParsedGesture(base: simple))
            }
        }

        guard valueStack.count == 1, let result = valueStack.first else {
            return nil
        }
        self = result
    }

    private static func parseSimpleGesture(_ call: ModifierCall) -> BaseGesture? {
        if call.isInitializerCall(for: "DragGesture", allowImplicitInit: false) {
            var minimumDistance: CGFloat?
            var coordinateSpace: ParsedCoordinateSpace?
            for arg in call.arguments {
                switch arg.label {
                case "minimumDistance":
                    guard minimumDistance == nil,
                          let parsed = CGFloat(nonNegativeFiniteSyntax: arg.expression) else {
                        return nil
                    }
                    minimumDistance = parsed
                case "coordinateSpace":
                    guard coordinateSpace == nil,
                          let parsed = ParsedCoordinateSpace(syntax: arg.expression) else {
                        return nil
                    }
                    coordinateSpace = parsed
                default:
                    return nil
                }
            }
            return .drag(
                minimumDistance: minimumDistance ?? 10,
                coordinateSpace: coordinateSpace ?? .local
            )
        }

        if call.isInitializerCall(for: ["MagnificationGesture", "MagnifyGesture"], allowImplicitInit: false) {
            var minimumScaleDelta: CGFloat?
            for arg in call.arguments {
                switch arg.label {
                case "minimumScaleDelta":
                    guard minimumScaleDelta == nil,
                          let parsed = CGFloat(nonNegativeFiniteSyntax: arg.expression) else {
                        return nil
                    }
                    minimumScaleDelta = parsed
                default:
                    return nil
                }
            }
            return .magnification(minimumScaleDelta: minimumScaleDelta ?? 0.01)
        }

        if call.isInitializerCall(for: ["RotationGesture", "RotateGesture"], allowImplicitInit: false) {
            var minimumAngleDelta: Angle?
            for arg in call.arguments {
                switch arg.label {
                case "minimumAngleDelta":
                    guard minimumAngleDelta == nil,
                          let parsed = Angle(syntax: arg.expression),
                          parsed.degrees.isFinite else {
                        return nil
                    }
                    minimumAngleDelta = parsed
                default:
                    return nil
                }
            }
            return .rotation(minimumAngleDelta: minimumAngleDelta ?? .degrees(1))
        }

        if call.isInitializerCall(for: "LongPressGesture", allowImplicitInit: false) {
            var minimumDuration: Double?
            var maximumDistance: CGFloat?
            for arg in call.arguments {
                switch arg.label {
                case "minimumDuration":
                    guard minimumDuration == nil,
                          let parsed = Double(nonNegativeFiniteSyntax: arg.expression) else {
                        return nil
                    }
                    minimumDuration = parsed
                case "maximumDistance":
                    guard maximumDistance == nil,
                          let parsed = CGFloat(nonNegativeFiniteSyntax: arg.expression) else {
                        return nil
                    }
                    maximumDistance = parsed
                default:
                    return nil
                }
            }
            return .longPress(
                minimumDuration: minimumDuration ?? 0.5,
                maximumDistance: maximumDistance ?? 10
            )
        }

        if call.isInitializerCall(for: "TapGesture", allowImplicitInit: false) {
            var count: Int?
            for arg in call.arguments {
                switch arg.label {
                case "count":
                    guard count == nil,
                          let parsed = Int(syntax: arg.expression),
                          parsed > 0 else {
                        return nil
                    }
                    count = parsed
                default:
                    return nil
                }
            }
            return .tap(count: count ?? 1)
        }

        return nil
    }
}

// MARK: - AnyGesture Creation

extension ParsedGesture {
    /// Equatable value payload used for arbitrary dynamic gesture compositions via `AnyGesture`.
    /// All numeric values are pre-sanitized to finite `Double` so equality is always reflexive
    /// and JSON serialization never drops events with `FYRE-EVT-001`.
    private indirect enum GesturePayload: Equatable, Sendable {
        case drag(
            locationX: Double,
            locationY: Double,
            startX: Double,
            startY: Double,
            translationWidth: Double,
            translationHeight: Double,
            velocityWidth: Double,
            velocityHeight: Double
        )
        case magnification(Double)
        case rotation(Double)
        case longPress(isPressing: Bool, minimumDuration: Double)
        case tap(count: Int)
        case sequencedFirst(GesturePayload)
        case sequencedSecond(first: GesturePayload, second: GesturePayload?)
        case simultaneous(first: GesturePayload?, second: GesturePayload?)
        case exclusiveFirst(GesturePayload)
        case exclusiveSecond(GesturePayload)
        case unsupported

        func toDetailDictionary() -> [String: Any] {
            switch self {
            case let .drag(locX, locY, startX, startY, transW, transH, velW, velH):
                return [
                    "type": "drag",
                    "location": ["x": locX, "y": locY],
                    "startLocation": ["x": startX, "y": startY],
                    "translation": ["width": transW, "height": transH],
                    "velocity": ["width": velW, "height": velH],
                ]
            case .magnification(let scale):
                return ["type": "magnification", "magnification": scale]
            case .rotation(let degrees):
                return ["type": "rotation", "rotation": degrees]
            case .longPress(let isPressing, let minimumDuration):
                return ["type": "longPress", "isPressing": isPressing, "minimumDuration": minimumDuration]
            case .tap(let count):
                return ["type": "tap", "count": count]
            case .sequencedFirst(let first):
                return ["phase": "first", "first": first.toDetailDictionary()]
            case .sequencedSecond(let first, let second):
                var dict: [String: Any] = [
                    "phase": "second",
                    "first": first.toDetailDictionary(),
                ]
                if let second {
                    dict["second"] = second.toDetailDictionary()
                }
                return dict
            case .simultaneous(let first, let second):
                var dict: [String: Any] = [:]
                if let first {
                    dict["first"] = first.toDetailDictionary()
                }
                if let second {
                    dict["second"] = second.toDetailDictionary()
                }
                return dict
            case .exclusiveFirst(let first):
                return ["branch": "first", "gesture": first.toDetailDictionary()]
            case .exclusiveSecond(let second):
                return ["branch": "second", "gesture": second.toDetailDictionary()]
            case .unsupported:
                return ["type": "unsupported"]
            }
        }
    }

    private static func finiteDouble(_ value: CGFloat) -> Double {
        let doubleValue = Double(value)
        guard doubleValue.isFinite else { return 0 }
        return doubleValue == 0 ? 0 : doubleValue
    }

    private static func finiteDouble(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return value == 0 ? 0 : value
    }

    #if !os(tvOS)
    private static func dragDetail(from value: DragGesture.Value) -> [String: Any] {
        [
            "location": ["x": finiteDouble(value.location.x), "y": finiteDouble(value.location.y)],
            "startLocation": ["x": finiteDouble(value.startLocation.x), "y": finiteDouble(value.startLocation.y)],
            "translation": ["width": finiteDouble(value.translation.width), "height": finiteDouble(value.translation.height)],
            "velocity": ["width": finiteDouble(value.velocity.width), "height": finiteDouble(value.velocity.height)],
        ]
    }
    #endif

    /// Creates an `AnyGesture<Void>` from this parsed gesture.
    /// It dispatches the events that the page names via `FyreTabSession`, and no others.
    @MainActor
    func makeGesture(node: FyreNode, session: FyreTabSession) -> AnyGesture<Void> {
        let pair: AnyGesture<Void>? = switch base {
        case .sequenced(let first, let second):
            makeSequencedGesture(first: first, second: second, node: node, session: session)
        case .simultaneous(let first, let second):
            makeSimultaneousGesture(first: first, second: second, node: node, session: session)
        case .exclusive(let first, let second):
            makeExclusiveGesture(first: first, second: second, node: node, session: session)
        case .drag, .magnification, .rotation, .longPress, .tap:
            nil
        }
        return pair ?? AnyGesture(valueGesture(node: node, session: session).map { _ in () })
    }

    // MARK: - Single Gestures

    /// Sends the events that this gesture names.
    @MainActor
    private func withOwnEvents<G: Gesture>(
        _ gesture: G,
        node: FyreNode,
        session: FyreTabSession,
        changed: @escaping (G.Value) -> [String: Any],
        ended: @escaping (G.Value) -> [String: Any]
    ) -> AnyGesture<G.Value> where G.Value: Equatable {
        var result = AnyGesture(gesture)
        if let onChanged {
            result = AnyGesture(result.onChanged { dispatchEvent(onChanged, node: node, session: session, detail: changed($0)) })
        }
        if let onEnded {
            result = AnyGesture(result.onEnded { dispatchEvent(onEnded, node: node, session: session, detail: ended($0)) })
        }
        return result
    }

    #if !os(tvOS)
    @MainActor
    private func dragGesture(node: FyreNode, session: FyreTabSession) -> AnyGesture<DragGesture.Value>? {
        guard case .drag(let minimumDistance, let coordinateSpace) = base else { return nil }
        let gesture = DragGesture(minimumDistance: minimumDistance, coordinateSpace: coordinateSpace.coordinateSpace)
        return withOwnEvents(gesture, node: node, session: session, changed: Self.dragDetail, ended: Self.dragDetail)
    }
    #endif

    #if !os(tvOS) && !os(watchOS)
    @MainActor
    private func magnificationGesture(node: FyreNode, session: FyreTabSession) -> AnyGesture<CGFloat>? {
        guard case .magnification(let minimumScaleDelta) = base else { return nil }
        let detail = { (scale: CGFloat) in ["magnification": Self.finiteDouble(scale)] }
        let gesture = MagnificationGesture(minimumScaleDelta: minimumScaleDelta)
        return withOwnEvents(gesture, node: node, session: session, changed: detail, ended: detail)
    }

    @MainActor
    private func rotationGesture(node: FyreNode, session: FyreTabSession) -> AnyGesture<Angle>? {
        guard case .rotation(let minimumAngleDelta) = base else { return nil }
        let detail = { (angle: Angle) in ["rotation": Self.finiteDouble(angle.degrees)] }
        let gesture = RotationGesture(minimumAngleDelta: minimumAngleDelta)
        return withOwnEvents(gesture, node: node, session: session, changed: detail, ended: detail)
    }
    #endif

    @MainActor
    private func longPressGesture(node: FyreNode, session: FyreTabSession) -> (gesture: AnyGesture<Bool>, duration: Double)? {
        guard case .longPress(let minimumDuration, let maximumDistance) = base else { return nil }
        let duration = Self.finiteDouble(minimumDuration)
        let gesture = withOwnEvents(
            makeLongPressGesture(minimumDuration: minimumDuration, maximumDistance: maximumDistance),
            node: node,
            session: session,
            changed: { ["isPressing": $0, "minimumDuration": duration] },
            ended: { _ in ["minimumDuration": duration] }
        )
        return (gesture, duration)
    }

    /// The value is always `true`. A tap ends, but never changes.
    @MainActor
    private func tapGesture(node: FyreNode, session: FyreTabSession) -> (gesture: AnyGesture<Bool>, count: Int)? {
        guard case .tap(let count) = base else { return nil }
        let gesture = ParsedGesture(base: base, onEnded: onEnded).withOwnEvents(
            TapGesture(count: count).map { true },
            node: node,
            session: session,
            changed: { _ in [:] },
            ended: { _ in ["count": count] }
        )
        return (gesture, count)
    }

    // MARK: - Dynamic Composed Value Gesture Builder

    @MainActor
    private func valueGesture(node: FyreNode, session: FyreTabSession) -> AnyGesture<GesturePayload> {
        #if !os(tvOS)
        if let drag = dragGesture(node: node, session: session) {
            return AnyGesture(drag.map { value in
                GesturePayload.drag(
                    locationX: Self.finiteDouble(value.location.x),
                    locationY: Self.finiteDouble(value.location.y),
                    startX: Self.finiteDouble(value.startLocation.x),
                    startY: Self.finiteDouble(value.startLocation.y),
                    translationWidth: Self.finiteDouble(value.translation.width),
                    translationHeight: Self.finiteDouble(value.translation.height),
                    velocityWidth: Self.finiteDouble(value.velocity.width),
                    velocityHeight: Self.finiteDouble(value.velocity.height)
                )
            })
        }
        #endif
        #if !os(tvOS) && !os(watchOS)
        if let magnification = magnificationGesture(node: node, session: session) {
            return AnyGesture(magnification.map { GesturePayload.magnification(Self.finiteDouble($0)) })
        }
        if let rotation = rotationGesture(node: node, session: session) {
            return AnyGesture(rotation.map { GesturePayload.rotation(Self.finiteDouble($0.degrees)) })
        }
        #endif
        if let press = longPressGesture(node: node, session: session) {
            return AnyGesture(press.gesture.map { GesturePayload.longPress(isPressing: $0, minimumDuration: press.duration) })
        }
        if let tap = tapGesture(node: node, session: session) {
            return AnyGesture(tap.gesture.map { _ in GesturePayload.tap(count: tap.count) })
        }
        if let composed = composedValueGesture(node: node, session: session) {
            return withOwnEvents(
                composed,
                node: node,
                session: session,
                changed: { $0.toDetailDictionary() },
                ended: { $0.toDetailDictionary() }
            )
        }
        return AnyGesture(
            LongPressGesture(minimumDuration: .greatestFiniteMagnitude)
                .map { _ in GesturePayload.unsupported }
        )
    }

    /// The gestures inside this one send their own events, this one does not.
    @MainActor
    private func composedValueGesture(node: FyreNode, session: FyreTabSession) -> AnyGesture<GesturePayload>? {
        switch base {
        case .sequenced(let first, let second):
            return AnyGesture(
                first.valueGesture(node: node, session: session)
                    .sequenced(before: second.valueGesture(node: node, session: session))
                    .map { value in
                        switch value {
                        case .first(let firstPayload):
                            return GesturePayload.sequencedFirst(firstPayload)
                        case .second(let firstPayload, let secondPayload):
                            return GesturePayload.sequencedSecond(first: firstPayload, second: secondPayload)
                        }
                    }
            )

        case .simultaneous(let first, let second):
            return AnyGesture(
                first.valueGesture(node: node, session: session)
                    .simultaneously(with: second.valueGesture(node: node, session: session))
                    .map { value in
                        GesturePayload.simultaneous(first: value.first, second: value.second)
                    }
            )

        case .exclusive(let first, let second):
            return AnyGesture(
                first.valueGesture(node: node, session: session)
                    .exclusively(before: second.valueGesture(node: node, session: session))
                    .map { value in
                        switch value {
                        case .first(let firstPayload):
                            return GesturePayload.exclusiveFirst(firstPayload)
                        case .second(let secondPayload):
                            return GesturePayload.exclusiveSecond(secondPayload)
                        }
                    }
            )

        case .drag, .magnification, .rotation, .longPress, .tap:
            return nil
        }
    }

    // MARK: - Pairs That Have a Detail of Their Own

    @MainActor
    private func makeSequencedGesture(first: ParsedGesture, second: ParsedGesture, node: FyreNode, session: FyreTabSession) -> AnyGesture<Void>? {
        #if !os(tvOS)
        if let press = first.longPressGesture(node: node, session: session), let drag = second.dragGesture(node: node, session: session) {
            return AnyGesture(
                press.gesture
                    .sequenced(before: drag)
                    .onChanged { value in
                        switch value {
                        case .first(true):
                            dispatchEvent(onChanged, node: node, session: session, detail: [
                                "phase": "longPress",
                                "completed": true,
                            ])
                        case .second(true, let drag):
                            if let drag {
                                dispatchEvent(onChanged, node: node, session: session, detail: [
                                    "phase": "drag",
                                    "location": ["x": Self.finiteDouble(drag.location.x), "y": Self.finiteDouble(drag.location.y)],
                                    "translation": ["width": Self.finiteDouble(drag.translation.width), "height": Self.finiteDouble(drag.translation.height)],
                                    "velocity": ["width": Self.finiteDouble(drag.velocity.width), "height": Self.finiteDouble(drag.velocity.height)],
                                ])
                            }
                        default:
                            break
                        }
                    }
                    .onEnded { value in
                        if case .second(true, let drag) = value, let drag {
                            dispatchEvent(onEnded, node: node, session: session, detail: [
                                "first": ["type": "longPress", "completed": true],
                                "second": [
                                    "type": "drag",
                                    "location": ["x": Self.finiteDouble(drag.location.x), "y": Self.finiteDouble(drag.location.y)],
                                    "translation": ["width": Self.finiteDouble(drag.translation.width), "height": Self.finiteDouble(drag.translation.height)],
                                    "velocity": ["width": Self.finiteDouble(drag.velocity.width), "height": Self.finiteDouble(drag.velocity.height)],
                                ],
                            ])
                        }
                    }
                    .map { _ in () }
            )
        }

        if let (tap, count) = first.tapGesture(node: node, session: session), let drag = second.dragGesture(node: node, session: session) {
            return AnyGesture(
                tap
                    .sequenced(before: drag)
                    .onChanged { value in
                        switch value {
                        case .first:
                            dispatchEvent(onChanged, node: node, session: session, detail: [
                                "phase": "tap",
                                "count": count,
                            ])
                        case .second(_, let drag):
                            if let drag {
                                dispatchEvent(onChanged, node: node, session: session, detail: [
                                    "phase": "drag",
                                    "location": ["x": Self.finiteDouble(drag.location.x), "y": Self.finiteDouble(drag.location.y)],
                                    "translation": ["width": Self.finiteDouble(drag.translation.width), "height": Self.finiteDouble(drag.translation.height)],
                                    "velocity": ["width": Self.finiteDouble(drag.velocity.width), "height": Self.finiteDouble(drag.velocity.height)],
                                ])
                            }
                        }
                    }
                    .onEnded { value in
                        if case .second(_, let drag) = value, let drag {
                            dispatchEvent(onEnded, node: node, session: session, detail: [
                                "first": ["type": "tap", "count": count],
                                "second": [
                                    "type": "drag",
                                    "location": ["x": Self.finiteDouble(drag.location.x), "y": Self.finiteDouble(drag.location.y)],
                                    "translation": ["width": Self.finiteDouble(drag.translation.width), "height": Self.finiteDouble(drag.translation.height)],
                                    "velocity": ["width": Self.finiteDouble(drag.velocity.width), "height": Self.finiteDouble(drag.velocity.height)],
                                ],
                            ])
                        }
                    }
                    .map { _ in () }
            )
        }
        #endif

        return nil
    }

    @MainActor
    private func makeSimultaneousGesture(first: ParsedGesture, second: ParsedGesture, node: FyreNode, session: FyreTabSession) -> AnyGesture<Void>? {
        #if !os(tvOS) && !os(watchOS)
        if let first = first.magnificationGesture(node: node, session: session), let second = second.rotationGesture(node: node, session: session) {
            return AnyGesture(
                first
                    .simultaneously(with: second)
                    .onChanged { value in
                        var detail: [String: Any] = [:]
                        if let mag = value.first { detail["magnification"] = Self.finiteDouble(mag) }
                        if let rot = value.second { detail["rotation"] = Self.finiteDouble(rot.degrees) }
                        dispatchEvent(onChanged, node: node, session: session, detail: detail)
                    }
                    .onEnded { value in
                        var detail: [String: Any] = [:]
                        if let mag = value.first { detail["magnification"] = Self.finiteDouble(mag) }
                        if let rot = value.second { detail["rotation"] = Self.finiteDouble(rot.degrees) }
                        dispatchEvent(onEnded, node: node, session: session, detail: detail)
                    }
                    .map { _ in () }
            )
        }

        if let first = first.rotationGesture(node: node, session: session), let second = second.magnificationGesture(node: node, session: session) {
            return AnyGesture(
                first
                    .simultaneously(with: second)
                    .onChanged { value in
                        var detail: [String: Any] = [:]
                        if let rot = value.first { detail["rotation"] = Self.finiteDouble(rot.degrees) }
                        if let mag = value.second { detail["magnification"] = Self.finiteDouble(mag) }
                        dispatchEvent(onChanged, node: node, session: session, detail: detail)
                    }
                    .onEnded { value in
                        var detail: [String: Any] = [:]
                        if let rot = value.first { detail["rotation"] = Self.finiteDouble(rot.degrees) }
                        if let mag = value.second { detail["magnification"] = Self.finiteDouble(mag) }
                        dispatchEvent(onEnded, node: node, session: session, detail: detail)
                    }
                    .map { _ in () }
            )
        }

        if let first = first.dragGesture(node: node, session: session), let second = second.rotationGesture(node: node, session: session) {
            return AnyGesture(
                first
                    .simultaneously(with: second)
                    .onChanged { value in
                        var detail: [String: Any] = [:]
                        if let drag = value.first {
                            detail["location"] = ["x": Self.finiteDouble(drag.location.x), "y": Self.finiteDouble(drag.location.y)]
                            detail["translation"] = ["width": Self.finiteDouble(drag.translation.width), "height": Self.finiteDouble(drag.translation.height)]
                            detail["velocity"] = ["width": Self.finiteDouble(drag.velocity.width), "height": Self.finiteDouble(drag.velocity.height)]
                        }
                        if let rot = value.second { detail["rotation"] = Self.finiteDouble(rot.degrees) }
                        dispatchEvent(onChanged, node: node, session: session, detail: detail)
                    }
                    .onEnded { value in
                        var detail: [String: Any] = [:]
                        if let drag = value.first {
                            detail["location"] = ["x": Self.finiteDouble(drag.location.x), "y": Self.finiteDouble(drag.location.y)]
                            detail["translation"] = ["width": Self.finiteDouble(drag.translation.width), "height": Self.finiteDouble(drag.translation.height)]
                            detail["velocity"] = ["width": Self.finiteDouble(drag.velocity.width), "height": Self.finiteDouble(drag.velocity.height)]
                        }
                        if let rot = value.second { detail["rotation"] = Self.finiteDouble(rot.degrees) }
                        dispatchEvent(onEnded, node: node, session: session, detail: detail)
                    }
                    .map { _ in () }
            )
        }

        if let first = first.dragGesture(node: node, session: session), let second = second.magnificationGesture(node: node, session: session) {
            return AnyGesture(
                first
                    .simultaneously(with: second)
                    .onChanged { value in
                        var detail: [String: Any] = [:]
                        if let drag = value.first {
                            detail["location"] = ["x": Self.finiteDouble(drag.location.x), "y": Self.finiteDouble(drag.location.y)]
                            detail["translation"] = ["width": Self.finiteDouble(drag.translation.width), "height": Self.finiteDouble(drag.translation.height)]
                            detail["velocity"] = ["width": Self.finiteDouble(drag.velocity.width), "height": Self.finiteDouble(drag.velocity.height)]
                        }
                        if let mag = value.second { detail["magnification"] = Self.finiteDouble(mag) }
                        dispatchEvent(onChanged, node: node, session: session, detail: detail)
                    }
                    .onEnded { value in
                        var detail: [String: Any] = [:]
                        if let drag = value.first {
                            detail["location"] = ["x": Self.finiteDouble(drag.location.x), "y": Self.finiteDouble(drag.location.y)]
                            detail["translation"] = ["width": Self.finiteDouble(drag.translation.width), "height": Self.finiteDouble(drag.translation.height)]
                            detail["velocity"] = ["width": Self.finiteDouble(drag.velocity.width), "height": Self.finiteDouble(drag.velocity.height)]
                        }
                        if let mag = value.second { detail["magnification"] = Self.finiteDouble(mag) }
                        dispatchEvent(onEnded, node: node, session: session, detail: detail)
                    }
                    .map { _ in () }
            )
        }
        #endif

        return nil
    }

    @MainActor
    private func makeExclusiveGesture(first: ParsedGesture, second: ParsedGesture, node: FyreNode, session: FyreTabSession) -> AnyGesture<Void>? {
        if let (tap, count) = first.tapGesture(node: node, session: session), let (press, duration) = second.longPressGesture(node: node, session: session) {
            return AnyGesture(
                tap
                    .exclusively(before: press)
                    .onEnded { value in
                        switch value {
                        case .first:
                            dispatchEvent(onEnded, node: node, session: session, detail: ["gesture": "tap", "count": count])
                        case .second:
                            dispatchEvent(onEnded, node: node, session: session, detail: ["gesture": "longPress", "duration": duration])
                        }
                    }
                    .map { _ in () }
            )
        }

        if let (press, duration) = first.longPressGesture(node: node, session: session), let (tap, count) = second.tapGesture(node: node, session: session) {
            return AnyGesture(
                press
                    .exclusively(before: tap)
                    .onEnded { value in
                        switch value {
                        case .first:
                            dispatchEvent(onEnded, node: node, session: session, detail: ["gesture": "longPress", "duration": duration])
                        case .second:
                            dispatchEvent(onEnded, node: node, session: session, detail: ["gesture": "tap", "count": count])
                        }
                    }
                    .map { _ in () }
            )
        }

        return nil
    }

    private func makeLongPressGesture(minimumDuration: Double, maximumDistance: CGFloat) -> LongPressGesture {
        #if os(tvOS)
        return LongPressGesture(minimumDuration: minimumDuration)
        #else
        return LongPressGesture(minimumDuration: minimumDuration, maximumDistance: maximumDistance)
        #endif
    }

    // MARK: - Event Dispatch

    @MainActor
    private func dispatchEvent(_ eventName: String?, node: FyreNode, session: FyreTabSession, detail: [String: Any]) {
        guard let eventName, session.hearsGestures else { return }
        session.dispatchCustomEvent(node.id, name: eventName, detail: detail, isFromUser: true)
    }
}
