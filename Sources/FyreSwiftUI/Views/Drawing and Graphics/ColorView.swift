//
//  ColorView.swift
//  FyreSwiftUI
//

import SwiftUI

/// A rectangle filled with a particular SwiftUI color.
///
/// Supports the names of SwiftUI and CSS, CSS hex (`#RGB`, `#RGBA`, `#RRGGBB`, `#RRGGBBAA`),
/// CSS `rgb(...)` / `rgba(...)`, RGB channels (`red`, `green`, `blue`), HSB channels, or grayscale (`white`).
struct ColorView: View {
    let node: FyreNode
    let session: FyreTabSession?

    private var opacity: Double {
        guard let raw = node.finiteDouble(for: "opacity", session: session) else {
            return 1.0
        }
        return min(max(raw, 0.0), 1.0)
    }

    private var name: String? {
        node.attributeValue(for: "name")
    }

    private var red: Double? {
        node.finiteDouble(for: "red", session: session)
    }

    private var green: Double? {
        node.finiteDouble(for: "green", session: session)
    }

    private var blue: Double? {
        node.finiteDouble(for: "blue", session: session)
    }

    private var white: Double? {
        node.finiteDouble(for: "white", session: session)
    }

    private var hue: Double? {
        node.finiteDouble(for: "hue", session: session)
    }

    private var saturation: Double? {
        node.finiteDouble(for: "saturation", session: session)
    }

    private var brightness: Double? {
        node.finiteDouble(for: "brightness", session: session)
    }

    private var colorSpace: SwiftUI.Color.RGBColorSpace {
        node.words(for: "colorSpace", RGBColorSpaceParseStrategy(), session: session) ?? .sRGB
    }

    var body: some View {
        if let named = name.flatMap(SwiftUI.Color.init(fromNamedOrCSSHex:)) {
            if opacity == 1 {
                named
            } else {
                named.opacity(opacity)
            }
        } else if let red, let green, let blue {
            SwiftUI.Color(
                colorSpace,
                red: red,
                green: green,
                blue: blue,
                opacity: opacity
            )
        } else if let hue, let saturation, let brightness {
            SwiftUI.Color(
                hue: hue,
                saturation: saturation,
                brightness: brightness,
                opacity: opacity
            )
        } else if let white {
            SwiftUI.Color(
                colorSpace,
                white: white,
                opacity: opacity
            )
        } else {
            SwiftUI.Color.clear
        }
    }
}

struct RGBColorSpaceParseStrategy: PlainWords {
    static let expected = "sRGB, sRGBLinear or displayP3"

    func parse(_ value: String) throws -> SwiftUI.Color.RGBColorSpace {
        switch value.word {
        case "displayP3":
            return .displayP3
        case "sRGB":
            return .sRGB
        case "sRGBLinear":
            return .sRGBLinear
        default:
            throw PlainWordsError.unknown
        }
    }
}

/// Helpers for creating a SwiftUI `Color` from named colors, CSS hex, or CSS `rgb`/`rgba`.
extension SwiftUI.Color {
    /// Constructs a Color from a CSS hex string (`#RGB`, `#RGBA`, `#RRGGBB`, or `#RRGGBBAA`).
    init?(fromCSSHex string: String?) {
        guard let raw = string?.trimmingCharacters(in: .whitespacesAndNewlines),
              raw.hasPrefix("#"),
              let (r, g, b, a) = FyreCSSColor.parseHex(String(raw.dropFirst()))
        else {
            return nil
        }
        self.init(red: Double(r), green: Double(g), blue: Double(b), opacity: Double(a))
    }

    /// Constructs a Color from a CSS `rgb(...)` or `rgba(...)` functional color string.
    init?(fromCSSRGB string: String?) {
        guard let raw = string?.trimmingCharacters(in: .whitespacesAndNewlines),
              let (r, g, b, a) = FyreCSSColor.parseRGBFunction(raw)
        else {
            return nil
        }
        self.init(red: Double(r), green: Double(g), blue: Double(b), opacity: Double(a))
    }

    /// Constructs a Color from a CSS `hsl(...)` or `hsla(...)` functional color string.
    init?(fromCSSHSL string: String?) {
        guard let raw = string?.trimmingCharacters(in: .whitespacesAndNewlines),
              let (r, g, b, a) = FyreCSSColor.parseHSLFunction(raw)
        else {
            return nil
        }
        self.init(red: Double(r), green: Double(g), blue: Double(b), opacity: Double(a))
    }

    /// Constructs a Color from a name of SwiftUI, CSS hex, CSS `rgb`/`rgba`,
    /// CSS `hsl`/`hsla`, CSS named color, or asset catalog color name.
    init?(fromNamedOrCSSHex string: String?) {
        guard let raw = string?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }

        let lower = raw.lowercased()

        // Invalid `#...`, `rgb...`, or `hsl...` strings return `nil` instead of falling back to asset catalog lookup.
        if lower.hasPrefix("#") {
            guard let hexColor = Self(fromCSSHex: raw) else { return nil }
            self = hexColor
            return
        }
        if lower.hasPrefix("rgb(") || lower.hasPrefix("rgba(") {
            guard let rgbColor = Self(fromCSSRGB: raw) else { return nil }
            self = rgbColor
            return
        }
        if lower.hasPrefix("hsl(") || lower.hasPrefix("hsla(") {
            guard let hslColor = Self(fromCSSHSL: raw) else { return nil }
            self = hslColor
            return
        }

        if lower.hasPrefix("color(") {
            guard let (r, g, b, a) = FyreCSSColor.parseRGBA(from: raw) else { return nil }
            self = SwiftUI.Color(red: Double(r), green: Double(g), blue: Double(b), opacity: Double(a))
            return
        }
        if let color = Self(cssName: raw) {
            self = color
            return
        }
        // No color of an app has a name that is Swift, such as `.red`, `Color.red` or `red.opacity(0.5)`.
        guard !raw.hasPrefix("."), !raw.hasPrefix("Color."), !raw.contains(where: "()[]".contains) else { return nil }
        self.init(raw)
    }

    /// A color by its name in CSS. SwiftUI has some of them, too, and those look as in SwiftUI.
    init?(cssName name: String) {
        let name = name.lowercased()
        switch name {
        case "black":
            self = .black
        case "blue":
            self = .blue
        case "brown":
            self = .brown
        case "clear", "transparent":
            self = .clear
        case "cyan":
            self = .cyan
        case "gray", "grey":
            self = .gray
        case "green":
            self = .green
        case "indigo":
            self = .indigo
        case "mint":
            self = .mint
        case "orange":
            self = .orange
        case "pink":
            self = .pink
        case "purple":
            self = .purple
        case "red":
            self = .red
        case "teal":
            self = .teal
        case "white":
            self = .white
        case "yellow":
            self = .yellow
        case "accentcolor":
            self = .accentColor
        case "primary":
            self = .primary
        case "secondary":
            self = .secondary
        default:
            guard let (r, g, b, a) = FyreCSSColor.namedColorRGBA(for: name) else { return nil }
            self = SwiftUI.Color(red: Double(r), green: Double(g), blue: Double(b), opacity: Double(a))
        }
    }
}
