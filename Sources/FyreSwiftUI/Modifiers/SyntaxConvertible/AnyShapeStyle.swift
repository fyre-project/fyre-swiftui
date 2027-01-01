import SwiftUI

extension AnyShapeStyle: SyntaxConvertible {
    private enum StyleTransform {
        case secondary
        case tertiary
        case quaternary
        case quinary
        case opacity(Double)
        case blendMode(BlendMode)
        case shadow(ShadowStyle)
        case materialActiveAppearance(MaterialActiveAppearance)
    }

    init?(syntax: ModifierExpr) {
        // Iteratively peel chained style transforms (e.g., .blue.opacity(0.5).tertiary)
        // from outermost to innermost so deep chains never recurse on the call stack.
        var transforms: [StyleTransform] = []
        var current: ModifierExpr = syntax

        while true {
            if case .member(let base?, let name) = current {
                // Do not strip `.secondary`/`.tertiary`/etc. when `base` is a qualified type namespace
                // such as `Color.secondary` or `HierarchicalShapeStyle.secondary`.
                let isQualifiedStyleNamespace: Bool
                if let basePath = base.dottedIdentifierPath,
                   ModifierExpr.matchesAllowedTypePath(
                       basePath,
                       allowedTypes: ["Color", "HierarchicalShapeStyle"]
                   ) {
                    isQualifiedStyleNamespace = true
                } else {
                    isQualifiedStyleNamespace = false
                }

                if !isQualifiedStyleNamespace {
                    switch name {
                    case "secondary":
                        transforms.append(.secondary)
                        current = base
                        continue
                    case "tertiary":
                        transforms.append(.tertiary)
                        current = base
                        continue
                    case "quaternary":
                        transforms.append(.quaternary)
                        current = base
                        continue
                    case "quinary":
                        transforms.append(.quinary)
                        current = base
                        continue
                    default:
                        // Could be Color.red or similar qualified base — stop peeling.
                        break
                    }
                }
            } else if case .call(let functionCall) = current,
                      case .member(let base?, let methodName) = functionCall.callee {
                switch methodName {
                case "opacity":
                    guard functionCall.arguments.count == 1,
                          let firstArg = functionCall.unlabeledArgument(at: 0),
                          let opacity = Double(finiteSyntax: firstArg.expression) else {
                        return nil
                    }
                    transforms.append(.opacity(opacity))
                    current = base
                    continue
                case "blendMode":
                    guard functionCall.arguments.count == 1,
                          let firstArg = functionCall.unlabeledArgument(at: 0),
                          let blendMode = BlendMode(syntax: firstArg.expression) else {
                        return nil
                    }
                    transforms.append(.blendMode(blendMode))
                    current = base
                    continue
                case "shadow":
                    guard functionCall.arguments.count == 1,
                          let firstArg = functionCall.unlabeledArgument(at: 0),
                          let shadowStyle = ShadowStyle(syntax: firstArg.expression) else {
                        return nil
                    }
                    transforms.append(.shadow(shadowStyle))
                    current = base
                    continue
                case "materialActiveAppearance":
                    guard functionCall.arguments.count == 1, let argument = functionCall.unlabeledArgument(at: 0),
                          let appearance = MaterialActiveAppearance(syntax: argument.expression) else {
                        return nil
                    }
                    transforms.append(.materialActiveAppearance(appearance))
                    current = base
                    continue
                default:
                    break
                }
            }
            break
        }

        guard var style = Self.parseBaseStyle(current) else {
            return nil
        }

        for transform in transforms.reversed() {
            switch transform {
            case .secondary:
                style = AnyShapeStyle(style.secondary)
            case .tertiary:
                style = AnyShapeStyle(style.tertiary)
            case .quaternary:
                style = AnyShapeStyle(style.quaternary)
            case .quinary:
                style = AnyShapeStyle(style.quinary)
            case .opacity(let opacity):
                style = AnyShapeStyle(style.opacity(opacity))
            case .blendMode(let blendMode):
                style = AnyShapeStyle(style.blendMode(blendMode))
            case .shadow(let shadowStyle):
                style = AnyShapeStyle(style.shadow(shadowStyle))
            case .materialActiveAppearance(let appearance):
                style = AnyShapeStyle(style.materialActiveAppearance(appearance))
            }
        }

        self = style
    }

    // MARK: - Base Style Parsing

    private static func parseBaseStyle(_ syntax: ModifierExpr) -> AnyShapeStyle? {
        // Resolve implicit or explicitly qualified HierarchicalShapeStyle members BEFORE Color,
        // so `.primary` / `.secondary` preserve SwiftUI hierarchical foreground semantics while
        // `Color.primary` / `Color.secondary` fall through to `Color(syntax:)`.
        if let name = syntax.memberName(allowingBase: "HierarchicalShapeStyle") {
            switch name {
            case "primary":
                return AnyShapeStyle(HierarchicalShapeStyle.primary)
            case "secondary":
                return AnyShapeStyle(HierarchicalShapeStyle.secondary)
            case "tertiary":
                return AnyShapeStyle(HierarchicalShapeStyle.tertiary)
            case "quaternary":
                return AnyShapeStyle(HierarchicalShapeStyle.quaternary)
            case "quinary":
                return AnyShapeStyle(HierarchicalShapeStyle.quinary)
            default:
                break
            }
        }

        // Try Color (handles .red, Color.red, Color.primary, Color.secondary, Color(red:green:blue:), etc.)
        if let color = Color(syntax: syntax) {
            return AnyShapeStyle(color)
        }

        // `.red.gradient`
        if let gradient = AnyGradient(syntax: syntax) {
            return AnyShapeStyle(gradient)
        }

        // Materials (implicit `.regularMaterial` or qualified `Material.regularMaterial`)
        if let name = syntax.memberName(allowingBase: "Material") {
            switch name {
            case "ultraThinMaterial":
                return AnyShapeStyle(Material.ultraThinMaterial)
            case "thinMaterial":
                return AnyShapeStyle(Material.thinMaterial)
            case "regularMaterial":
                return AnyShapeStyle(Material.regularMaterial)
            case "thickMaterial":
                return AnyShapeStyle(Material.thickMaterial)
            case "ultraThickMaterial":
                return AnyShapeStyle(Material.ultraThickMaterial)
            #if !os(watchOS) && !os(tvOS)
            case "bar":
                return AnyShapeStyle(Material.bar)
            #endif
            default:
                break
            }
        }

        // `Material.thin`, which has no short form
        if case .member(_?, let name) = syntax, syntax.memberName(allowingBase: "Material") != nil {
            switch name {
            case "ultraThin": return AnyShapeStyle(Material.ultraThin)
            case "thin": return AnyShapeStyle(Material.thin)
            case "regular": return AnyShapeStyle(Material.regular)
            case "thick": return AnyShapeStyle(Material.thick)
            case "ultraThick": return AnyShapeStyle(Material.ultraThick)
            default: break
            }
        }

        // Standalone semantic styles require `base == nil`
        if case .member(let base, let name) = syntax,
           base == nil {
            switch name {
            case "foreground":
                return AnyShapeStyle(ForegroundStyle())
            case "background":
                return AnyShapeStyle(BackgroundStyle())
            #if !os(watchOS) && !os(tvOS)
            case "selection":
                return AnyShapeStyle(SelectionShapeStyle.selection)
            #endif
            case "separator":
                return AnyShapeStyle(SeparatorShapeStyle.separator)
            case "tint":
                return AnyShapeStyle(TintShapeStyle.tint)
            case "placeholder":
                return AnyShapeStyle(PlaceholderTextShapeStyle.placeholder)
            case "link":
                return AnyShapeStyle(LinkShapeStyle.link)
            case "fill":
                return AnyShapeStyle(FillShapeStyle.fill)
            #if !os(visionOS)
            case "windowBackground":
                return AnyShapeStyle(WindowBackgroundShapeStyle.windowBackground)
            #endif
            default:
                break
            }
        }

        // `.image(Image("wood"), scale: 0.5)`
        if let call = syntax.callValue,
           call.callee.memberName() == "image" || call.isInitializerCall(for: "ImagePaint", allowImplicitInit: false) {
            return imagePaint(call).map { AnyShapeStyle($0) }
        }

        if let style = syntax.callValue.flatMap(changedForeground) { return style }

        // `Gradient(colors: ...)` / `Gradient(stops: ...)`
        if let call = syntax.callValue,
           call.isInitializerCall(for: "Gradient", allowImplicitInit: false),
           let gradient = Gradient(syntax: syntax) {
            return AnyShapeStyle(gradient)
        }

        // `MeshGradient(width:height:points:colors:...)`
        if let mesh = MeshGradient(syntax: syntax) {
            return AnyShapeStyle(mesh)
        }

        // Gradients (.linearGradient(...), LinearGradient(...), etc.)
        if case .call(let functionCall) = syntax {
            return parseGradient(functionCall)
        }

        return nil
    }

    /// `.opacity(0.5)`, `.blendMode(.multiply)` and `.shadow(.inner(radius: 4))` without a style in front change the one from around.
    private static func changedForeground(_ call: ModifierCall) -> AnyShapeStyle? {
        guard call.arguments.count == 1, let value = call.unlabeledArgument(at: 0)?.expression else { return nil }
        switch call.callee.memberName() {
        case "opacity": return Double(finiteSyntax: value).map { AnyShapeStyle(.opacity($0)) }
        case "blendMode": return BlendMode(syntax: value).map { AnyShapeStyle(.blendMode($0)) }
        case "shadow": return ShadowStyle(syntax: value).map { AnyShapeStyle(.shadow($0)) }
        default: return nil
        }
    }

    private static func imagePaint(_ call: ModifierCall) -> ImagePaint? {
        let isType = call.callee.memberName() != "image"
        guard (try? call.validateArguments(
            allowedLabels: isType ? ["image", "sourceRect", "scale"] : ["sourceRect", "scale"], maxUnlabeled: isType ? 0 : 1, modifier: ""
        )) != nil else { return nil }
        guard let image = (isType ? call.argument(named: "image") : call.unlabeledArgument(at: 0)).flatMap({ Image(syntax: $0.expression) }) else {
            return nil
        }
        let rect = call.argument(named: "sourceRect").map { CGRect(syntax: $0.expression) } ?? CGRect(x: 0, y: 0, width: 1, height: 1)
        let scale = call.argument(named: "scale").map { CGFloat(positiveFiniteSyntax: $0.expression) } ?? 1
        guard let rect, let scale else { return nil }
        return ImagePaint(image: image, sourceRect: rect, scale: scale)
    }

    // MARK: - Gradient Parsing

    private enum GradientSource {
        case gradient(Gradient, isGradientArgument: Bool)
        case anyGradient(AnyGradient)
    }

    private static func parseGradient(_ functionCall: ModifierCall) -> AnyShapeStyle? {
        if let name = functionCall.callee.memberName() {
            switch name {
            case "linearGradient":
                return parseLinearGradient(functionCall, isType: false)
            case "radialGradient":
                return parseRadialGradient(functionCall, isType: false)
            case "angularGradient":
                return parseAngularGradient(functionCall, isType: false)
            case "conicGradient":
                return parseConicGradient(functionCall)
            case "ellipticalGradient":
                return parseEllipticalGradient(functionCall, isType: false)
            default:
                return nil
            }
        }

        if functionCall.isInitializerCall(for: "LinearGradient", allowImplicitInit: false) {
            return parseLinearGradient(functionCall, isType: true)
        }
        if functionCall.isInitializerCall(for: "RadialGradient", allowImplicitInit: false) {
            return parseRadialGradient(functionCall, isType: true)
        }
        if functionCall.isInitializerCall(for: "AngularGradient", allowImplicitInit: false) {
            return parseAngularGradient(functionCall, isType: true)
        }
        if functionCall.isInitializerCall(for: "EllipticalGradient", allowImplicitInit: false) {
            return parseEllipticalGradient(functionCall, isType: true)
        }

        return nil
    }

    private static func validateGradientArguments(
        _ call: ModifierCall,
        isType: Bool,
        extraLabels: Set<String>
    ) -> Bool {
        var allowed = extraLabels
        allowed.insert("colors")
        allowed.insert("stops")
        if isType {
            allowed.insert("gradient")
        }
        return (try? call.validateArguments(
            allowedLabels: allowed,
            maxUnlabeled: isType ? 0 : 1,
            modifier: ""
        )) != nil
    }

    private static func parseLinearGradient(_ functionCall: ModifierCall, isType: Bool) -> AnyShapeStyle? {
        guard validateGradientArguments(functionCall, isType: isType, extraLabels: ["startPoint", "endPoint"]),
              let source = parseGradientSource(functionCall, isType: isType),
              let startPoint = functionCall.argument(named: "startPoint").flatMap({ UnitPoint(syntax: $0.expression) }),
              let endPoint = functionCall.argument(named: "endPoint").flatMap({ UnitPoint(syntax: $0.expression) }) else {
            return nil
        }

        switch source {
        case .gradient(let gradient, _):
            return AnyShapeStyle(LinearGradient(gradient: gradient, startPoint: startPoint, endPoint: endPoint))
        case .anyGradient(let gradient):
            return AnyShapeStyle(.linearGradient(gradient, startPoint: startPoint, endPoint: endPoint))
        }
    }

    private static func parseRadialGradient(_ functionCall: ModifierCall, isType: Bool) -> AnyShapeStyle? {
        guard validateGradientArguments(
            functionCall,
            isType: isType,
            extraLabels: ["center", "startRadius", "endRadius"]
        ),
              let source = parseGradientSource(functionCall, isType: isType),
              let endRadius = functionCall.argument(named: "endRadius").flatMap({ CGFloat(nonNegativeFiniteSyntax: $0.expression) }) else {
            return nil
        }

        switch source {
        case .gradient(let gradient, _):
            guard let center = functionCall.argument(named: "center").flatMap({ UnitPoint(syntax: $0.expression) }),
                  let startRadius = functionCall.argument(named: "startRadius").flatMap({ CGFloat(nonNegativeFiniteSyntax: $0.expression) }) else {
                return nil
            }
            return AnyShapeStyle(RadialGradient(gradient: gradient, center: center, startRadius: startRadius, endRadius: endRadius))

        case .anyGradient(let gradient):
            let center: UnitPoint
            if let arg = functionCall.argument(named: "center") {
                guard let parsed = UnitPoint(syntax: arg.expression) else { return nil }
                center = parsed
            } else {
                center = .center
            }

            let startRadius: CGFloat
            if let arg = functionCall.argument(named: "startRadius") {
                guard let parsed = CGFloat(nonNegativeFiniteSyntax: arg.expression) else { return nil }
                startRadius = parsed
            } else {
                startRadius = 0
            }

            return AnyShapeStyle(.radialGradient(gradient, center: center, startRadius: startRadius, endRadius: endRadius))
        }
    }

    private static func parseAngularGradient(_ functionCall: ModifierCall, isType: Bool) -> AnyShapeStyle? {
        let extraLabels: Set<String> = isType
            ? ["center", "angle", "startAngle", "endAngle"]
            : ["center", "startAngle", "endAngle"]
        guard validateGradientArguments(functionCall, isType: isType, extraLabels: extraLabels),
              let source = parseGradientSource(functionCall, isType: isType) else {
            return nil
        }

        let center: UnitPoint
        if let arg = functionCall.argument(named: "center") {
            guard let parsed = UnitPoint(syntax: arg.expression) else { return nil }
            center = parsed
        } else if case .anyGradient = source {
            center = .center
        } else {
            return nil
        }

        if isType {
            guard case .gradient(let gradient, let isGradientArgument) = source else { return nil }
            let angleArg = functionCall.argument(named: "angle")
            let startAngleArg = functionCall.argument(named: "startAngle")
            let endAngleArg = functionCall.argument(named: "endAngle")

            if angleArg != nil && (startAngleArg != nil || endAngleArg != nil) {
                return nil
            }

            if let angleArg {
                guard let angle = Angle(syntax: angleArg.expression) else { return nil }
                return AnyShapeStyle(AngularGradient(gradient: gradient, center: center, angle: angle))
            }

            if startAngleArg == nil && endAngleArg == nil {
                return AnyShapeStyle(AngularGradient(gradient: gradient, center: center, angle: .zero))
            }

            let startAngle: Angle
            if let startAngleArg {
                guard let parsed = Angle(syntax: startAngleArg.expression) else { return nil }
                startAngle = parsed
            } else if isGradientArgument {
                startAngle = .zero
            } else {
                return nil
            }

            let endAngle: Angle
            if let endAngleArg {
                guard let parsed = Angle(syntax: endAngleArg.expression) else { return nil }
                endAngle = parsed
            } else if isGradientArgument {
                endAngle = .zero
            } else {
                return nil
            }

            return AnyShapeStyle(AngularGradient(gradient: gradient, center: center, startAngle: startAngle, endAngle: endAngle))
        }

        guard let startAngle = functionCall.argument(named: "startAngle").flatMap({ Angle(syntax: $0.expression) }),
              let endAngle = functionCall.argument(named: "endAngle").flatMap({ Angle(syntax: $0.expression) }) else {
            return nil
        }

        switch source {
        case .gradient(let gradient, _):
            return AnyShapeStyle(AngularGradient(gradient: gradient, center: center, startAngle: startAngle, endAngle: endAngle))
        case .anyGradient(let gradient):
            return AnyShapeStyle(.angularGradient(gradient, center: center, startAngle: startAngle, endAngle: endAngle))
        }
    }

    private static func parseConicGradient(_ functionCall: ModifierCall) -> AnyShapeStyle? {
        guard validateGradientArguments(functionCall, isType: false, extraLabels: ["center", "angle"]),
              let source = parseGradientSource(functionCall, isType: false) else {
            return nil
        }

        let center: UnitPoint
        if let arg = functionCall.argument(named: "center") {
            guard let parsed = UnitPoint(syntax: arg.expression) else { return nil }
            center = parsed
        } else if case .anyGradient = source {
            center = .center
        } else {
            return nil
        }

        let angle: Angle
        if let arg = functionCall.argument(named: "angle") {
            guard let parsed = Angle(syntax: arg.expression) else { return nil }
            angle = parsed
        } else {
            angle = .zero
        }

        switch source {
        case .gradient(let gradient, _):
            return AnyShapeStyle(AngularGradient(gradient: gradient, center: center, angle: angle))
        case .anyGradient(let gradient):
            return AnyShapeStyle(.conicGradient(gradient, center: center, angle: angle))
        }
    }

    private static func parseEllipticalGradient(_ functionCall: ModifierCall, isType: Bool) -> AnyShapeStyle? {
        guard validateGradientArguments(
            functionCall,
            isType: isType,
            extraLabels: ["center", "startRadiusFraction", "endRadiusFraction"]
        ),
              let source = parseGradientSource(functionCall, isType: isType) else {
            return nil
        }

        let center: UnitPoint
        if let arg = functionCall.argument(named: "center") {
            guard let parsed = UnitPoint(syntax: arg.expression) else { return nil }
            center = parsed
        } else {
            center = .center
        }

        let startRadiusFraction: CGFloat
        if let arg = functionCall.argument(named: "startRadiusFraction") {
            guard let parsed = CGFloat(nonNegativeFiniteSyntax: arg.expression) else { return nil }
            startRadiusFraction = parsed
        } else {
            startRadiusFraction = 0
        }

        let endRadiusFraction: CGFloat
        if let arg = functionCall.argument(named: "endRadiusFraction") {
            guard let parsed = CGFloat(nonNegativeFiniteSyntax: arg.expression) else { return nil }
            endRadiusFraction = parsed
        } else {
            endRadiusFraction = 0.5
        }

        switch source {
        case .gradient(let gradient, _):
            return AnyShapeStyle(
                EllipticalGradient(
                    gradient: gradient,
                    center: center,
                    startRadiusFraction: startRadiusFraction,
                    endRadiusFraction: endRadiusFraction
                )
            )
        case .anyGradient(let gradient):
            return AnyShapeStyle(
                .ellipticalGradient(
                    gradient,
                    center: center,
                    startRadiusFraction: startRadiusFraction,
                    endRadiusFraction: endRadiusFraction
                )
            )
        }
    }

    // MARK: - Colors of a Gradient

    /// Reads a gradient source: `gradient:`/`colors:`/`stops:` for type initializers, or unlabeled `Gradient`/`AnyGradient`, `colors:`, or `stops:` for dot forms.
    private static func parseGradientSource(_ functionCall: ModifierCall, isType: Bool) -> GradientSource? {
        let unlabeled = functionCall.unlabeledArgument(at: 0)
        let gradientArg = functionCall.argument(named: "gradient")
        let colorsArg = functionCall.argument(named: "colors")
        let stopsArg = functionCall.argument(named: "stops")

        if isType {
            guard unlabeled == nil else { return nil }
            let count = (gradientArg != nil ? 1 : 0)
                + (colorsArg != nil ? 1 : 0)
                + (stopsArg != nil ? 1 : 0)
            guard count == 1 else { return nil }

            if let gradientArg {
                guard let gradient = Gradient(syntax: gradientArg.expression) else { return nil }
                return .gradient(gradient, isGradientArgument: true)
            }
        } else {
            guard gradientArg == nil else { return nil }
            let count = (unlabeled != nil ? 1 : 0)
                + (colorsArg != nil ? 1 : 0)
                + (stopsArg != nil ? 1 : 0)
            guard count == 1 else { return nil }

            if let unlabeled {
                if let gradient = Gradient(syntax: unlabeled.expression) {
                    return .gradient(gradient, isGradientArgument: true)
                }
                if let anyGradient = AnyGradient(syntax: unlabeled.expression) {
                    return .anyGradient(anyGradient)
                }
                return nil
            }
        }

        if let colorsArg {
            guard let colors = [Color](syntax: colorsArg.expression) else { return nil }
            return .gradient(Gradient(colors: colors), isGradientArgument: false)
        }
        if let stopsArg {
            guard let stops = [Gradient.Stop](syntax: stopsArg.expression) else { return nil }
            return .gradient(Gradient(stops: stops), isGradientArgument: false)
        }
        return nil
    }
}
