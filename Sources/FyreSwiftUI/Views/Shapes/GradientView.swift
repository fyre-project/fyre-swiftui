//
//  GradientView.swift
//  FyreSwiftUI
//

import SwiftUI

/// Draws the gradients of SwiftUI. They fill the space that they get.
///
/// Every gradient takes its colors from one attribute:
/// - `colors`: `red,#0a84ff`, names of SwiftUI and CSS, or colors as CSS writes them
/// - `stops`: `[{"color": "red", "location": 0}, {"color": "blue", "location": 0.5}]`, as JSON
///
/// The other attributes, with what they mean when they are left out. A point can also be two numbers, such as `0.5,0`. An angle is in degrees.
/// - `<LinearGradient>`: `startPoint="leading"`, `endPoint="trailing"`
/// - `<RadialGradient>`: `center="center"`, `startRadius="0"`, `endRadius="100"`
/// - `<AngularGradient>`: `center="center"`, and either `angle="0"`, or `startAngle="0"` with `endAngle="360"`
/// - `<EllipticalGradient>`: `center="center"`, `startRadiusFraction="0"`, `endRadiusFraction="0.5"`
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
        node.reportUnknown("gradient", instead: "colors or stops", session: session)
        if let colors = node.colors(session: session) { return Gradient(colors: colors) }
        let stops: [GradientStop]? = node.json(for: "stops", example: #"[{"color": "red", "location": 0}]"#, session: session)
        return Gradient(stops: stops?.map(\.stop) ?? [])
    }

    private func point(_ name: String) -> UnitPoint? {
        node.words(for: name, UnitPointParseStrategy(), session: session)
    }

    private func angle(_ name: String) -> Angle? {
        node.attributeValue(for: name, expected: "a number of degrees such as 45", session: session) {
            FyreNumberParsing.parseDouble($0).map(Angle.degrees)
        }
    }
}

private struct GradientStop: Decodable {
    let stop: Gradient.Stop

    private enum Key: CodingKey { case color, location }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        guard let color = Color(fromNamedOrCSSHex: try values.decode(String.self, forKey: .color)) else { throw PlainWordsError.unknown }
        stop = Gradient.Stop(color: color, location: try values.decode(CGFloat.self, forKey: .location))
    }
}

/// Draws a `<MeshGradient>`, a grid of colors. It fills the space that it gets.
///
/// - `width`, `height`: how many points a row has, and how many rows there are
/// - `points`: `[[0, 0], [1, 0], [0, 1], [1, 1]]`, row by row, where `[1, 1]` is the bottom trailing corner. This is JSON
/// - `bezierPoints`: the same with control points, `[{"position": [0, 0], "leadingControlPoint": [0, 0],
///   "topControlPoint": [0, 0], "trailingControlPoint": [0.3, 0], "bottomControlPoint": [0, 0.3]}]`
/// - `colors`: `red,blue,green,yellow`, one for every point
/// - `background`: the color outside of the mesh, `clear` without it
/// - `smoothsColors`: `true` without it
/// - `colorSpace`: `device`, or `perceptual`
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
                background: node.attributeValue(
                    for: "background", expected: "a color such as red or #0a84ff", session: session, parse: Color.init(fromNamedOrCSSHex:)
                ) ?? .clear,
                smoothsColors: node.explicitBool(for: "smoothsColors", session: session) ?? true,
                colorSpace: node.value(for: "colorSpace", expected: "device or perceptual", session: session) ?? .device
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
        if let points: [SIMD2<Float>] = node.json(for: "points", example: "[[0, 0], [1, 0], [0, 1], [1, 1]]", session: session) {
            return .points(points)
        }
        let example = #"[{"position": [0, 0], "leadingControlPoint": [0, 0], "topControlPoint": [0, 0], "#
            + #""trailingControlPoint": [0.3, 0], "bottomControlPoint": [0, 0.3]}]"#
        let points: [MeshPoint]? = node.json(for: "bezierPoints", example: example, session: session)
        return points.map { .bezierPoints($0.map(\.point)) }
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

private struct MeshPoint: Decodable {
    let position, leadingControlPoint, topControlPoint, trailingControlPoint, bottomControlPoint: SIMD2<Float>

    var point: MeshGradient.BezierPoint {
        MeshGradient.BezierPoint(
            position: position, leadingControlPoint: leadingControlPoint, topControlPoint: topControlPoint,
            trailingControlPoint: trailingControlPoint, bottomControlPoint: bottomControlPoint
        )
    }
}

extension FyreNode {
    fileprivate func colors(session: FyreTabSession?) -> [Color]? {
        attributeValue(for: "colors", expected: "colors such as red,#0a84ff", session: session) { text in
            let words = text.words, colors = words.compactMap(Color.init(fromNamedOrCSSHex:))
            return colors.count == words.count ? colors : nil
        }
    }
}
