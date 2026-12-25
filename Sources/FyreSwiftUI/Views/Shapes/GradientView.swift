//
//  GradientView.swift
//  FyreSwiftUI
//

import SwiftUI

/// Draws the gradients of SwiftUI. They fill the space that they get.
///
/// Every gradient takes its colors from one attribute, written as in a `style`:
/// - `gradient`: `Gradient(colors: [.red, .blue])`
/// - `colors`: `[.red, .blue]`
/// - `stops`: `[.init(color: .red, location: 0), .init(color: .blue, location: 0.5)]`
///
/// The other attributes, with what they mean when they are left out:
/// - `<LinearGradient>`: `startPoint=".leading"`, `endPoint=".trailing"`
/// - `<RadialGradient>`: `center=".center"`, `startRadius="0"`, `endRadius="100"`
/// - `<AngularGradient>`: `center=".center"`, and either `angle=".zero"`, or
///   `startAngle=".zero"` with `endAngle=".degrees(360)"`
/// - `<EllipticalGradient>`: `center=".center"`, `startRadiusFraction="0"`, `endRadiusFraction="0.5"`
struct GradientView: View {
    let node: FyreNode
    let session: FyreTabSession?

    var body: some View {
        switch node.tagName {
        case "RadialGradient":
            RadialGradient(
                gradient: gradient,
                center: point("center") ?? .center,
                startRadius: node.nonNegativeCGFloat(for: "startRadius", session: session) ?? 0,
                endRadius: node.nonNegativeCGFloat(for: "endRadius", session: session) ?? 100
            )
        case "AngularGradient":
            let center = point("center") ?? .center
            let start = angle("startAngle")
            let end = angle("endAngle")
            if start == nil, end == nil {
                AngularGradient(gradient: gradient, center: center, angle: angle("angle") ?? .zero)
            } else {
                AngularGradient(
                    gradient: gradient,
                    center: center,
                    startAngle: start ?? .zero,
                    endAngle: end ?? .degrees(360)
                )
            }
        case "EllipticalGradient":
            EllipticalGradient(
                gradient: gradient,
                center: point("center") ?? .center,
                startRadiusFraction: node.nonNegativeCGFloat(for: "startRadiusFraction", session: session) ?? 0,
                endRadiusFraction: node.nonNegativeCGFloat(for: "endRadiusFraction", session: session) ?? 0.5
            )
        default:
            LinearGradient(
                gradient: gradient,
                startPoint: point("startPoint") ?? .leading,
                endPoint: point("endPoint") ?? .trailing
            )
        }
    }

    /// Without colors, a gradient draws nothing.
    private var gradient: Gradient {
        node.syntaxValue(for: "gradient", expected: "Gradient(colors: [.red, .blue])", session: session)
            ?? node.colors(session: session).map(Gradient.init(colors:))
            ?? node.syntaxValue(
                for: "stops",
                expected: "a list of stops such as [.init(color: .red, location: 0)]",
                session: session
            ).map(Gradient.init(stops:))
            ?? Gradient(colors: [])
    }

    private func point(_ name: String) -> UnitPoint? {
        node.syntaxValue(for: name, expected: "a point such as .topLeading or UnitPoint(x: 0.5, y: 0)", session: session)
    }

    private func angle(_ name: String) -> Angle? {
        node.syntaxValue(for: name, expected: "an angle such as .degrees(90) or .radians(1.5)", session: session)
    }
}

/// Draws a `<MeshGradient>`, a grid of colors. It fills the space that it gets.
///
/// - `width`, `height`: how many points a row has, and how many rows there are
/// - `points`: `[[0, 0], [1, 0], [0, 1], [1, 1]]`, row by row, where `[1, 1]` is the bottom trailing corner
/// - `bezierPoints`: the same with control points, `[.init(position: [0, 0], leadingControlPoint: [0, 0],
///   topControlPoint: [0, 0], trailingControlPoint: [0.3, 0], bottomControlPoint: [0, 0.3])]`
/// - `colors`: `[.red, .blue, .green, .yellow]`, one for every point
/// - `background`: the color outside of the mesh, `.clear` without it
/// - `smoothsColors`: `true` without it
/// - `colorSpace`: `.device`, or `.perceptual`
struct MeshGradientView: View {
    let node: FyreNode
    let session: FyreTabSession?

    var body: some View {
        if let width = count("width"), let height = count("height"), let locations,
           let colors = node.colors(session: session),
           hasEnough(locations, colors, width: width, height: height) {
            MeshGradient(
                width: width,
                height: height,
                locations: locations,
                colors: .colors(colors),
                background: node.syntaxValue(for: "background", expected: "a color such as .red", session: session) ?? .clear,
                smoothsColors: node.explicitBool(for: "smoothsColors", session: session) ?? true,
                colorSpace: node.syntaxValue(
                    for: "colorSpace",
                    expected: ".device or .perceptual",
                    session: session
                ) ?? .device
            )
        } else {
            SwiftUI.Color.clear
        }
    }

    private func count(_ name: String) -> Int? {
        node.attributeValue(for: name, expected: "a whole number above 0", session: session) {
            Int($0).flatMap { $0 > 0 ? $0 : nil }
        }
    }

    private var locations: MeshGradient.Locations? {
        node.syntaxValue(
            for: "points",
            expected: "a list of points such as [[0, 0], [1, 0], [0, 1], [1, 1]]",
            session: session
        ).map(MeshGradient.Locations.points)
            ?? node.syntaxValue(
                for: "bezierPoints",
                expected: "a list of points such as [.init(position: [0, 0], leadingControlPoint: [0, 0], "
                    + "topControlPoint: [0, 0], trailingControlPoint: [0.3, 0], bottomControlPoint: [0, 0.3])]",
                session: session
            ).map(MeshGradient.Locations.bezierPoints)
    }

    private func hasEnough(_ locations: MeshGradient.Locations, _ colors: [Color], width: Int, height: Int) -> Bool {
        let (name, pointCount) = switch locations {
        case .points(let points): ("points", points.count)
        case .bezierPoints(let points): ("bezierPoints", points.count)
        @unknown default: ("points", 0)
        }
        let (needed, isTooLarge) = width.multipliedReportingOverflow(by: height)
        if !isTooLarge, pointCount == needed, colors.count == needed { return true }
        FyreDiagnostics.emit(
            code: .attr001,
            message: "Ignored a mesh of \(width) by \(height) with \(pointCount) \(name) and \(colors.count) colors.",
            hint: "Give '\(name)' and 'colors' width times height entries each.",
            node: node,
            session: session,
            dedupeKey: "mesh-count:\(node.id):\(width):\(height):\(pointCount):\(colors.count)",
            deferSessionRecord: true
        )
        return false
    }
}

extension FyreNode {
    fileprivate func colors(session: FyreTabSession?) -> [Color]? {
        syntaxValue(for: "colors", expected: "a list of colors such as [.red, .blue]", session: session)
    }
}
