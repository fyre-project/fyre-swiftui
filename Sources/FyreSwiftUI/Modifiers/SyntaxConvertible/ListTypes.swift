import SwiftUI

// MARK: - ControlSize

extension ControlSize: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        guard let name = syntax.memberName(allowingBase: "ControlSize") else {
            return nil
        }

        switch name {
        case "mini":
            self = .mini
        case "small":
            self = .small
        case "regular":
            self = .regular
        case "large":
            self = .large
        case "extraLarge":
            self = .extraLarge
        default:
            return nil
        }
    }
}

// MARK: - AnyListStyle

/// The styles of a list that this system has. `ListStyle` itself cannot be a value.
enum AnyListStyle: String, Sendable, SyntaxConvertible {
    case automatic, plain
    #if os(iOS) || os(macOS) || os(visionOS)
    case inset, sidebar
    #endif
    #if os(iOS) || os(tvOS) || os(visionOS)
    case grouped
    #endif
    #if os(iOS) || os(visionOS)
    case insetGrouped
    #endif
    #if os(macOS)
    case bordered
    #endif
    #if os(watchOS)
    case carousel, elliptical
    #endif

    init?(syntax: ModifierExpr) {
        guard let name = syntax.memberName(allowingBase: "ListStyle"), let style = Self(rawValue: name) else { return nil }
        self = style
    }
}

// MARK: - AnyTableStyle

#if os(iOS) || os(macOS) || os(visionOS)
/// Type-erased table style for runtime parsing.
struct AnyTableStyle: @unchecked Sendable {
    enum Style {
        case automatic
        case inset
        #if os(macOS)
        case bordered
        #endif
    }

    let style: Style

    init(_ style: Style) {
        self.style = style
    }
}

extension AnyTableStyle: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        guard let name = syntax.memberName(allowingBase: "TableStyle") else {
            return nil
        }

        switch name {
        case "automatic":
            self.style = .automatic
        case "inset":
            self.style = .inset
        #if os(macOS)
        case "bordered":
            self.style = .bordered
        #endif
        default:
            return nil
        }
    }
}
#endif

// MARK: - VerticalEdge.Set

extension VerticalEdge.Set: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        if let single = Self.parseSingle(syntax) {
            self = single
            return
        }

        // Handle flat array syntax like [.top, .bottom] or [] (rejects nested arrays)
        if case .array(let elements) = syntax {
            var combined = VerticalEdge.Set()
            for element in elements {
                guard let edge = Self.parseSingle(element) else {
                    return nil
                }
                combined.formUnion(edge)
            }
            self = combined
            return
        }

        return nil
    }

    private static func parseSingle(_ syntax: ModifierExpr) -> VerticalEdge.Set? {
        guard let name = syntax.memberName(allowingBase: "VerticalEdge.Set") else {
            return nil
        }

        switch name {
        case "all":
            return .all
        case "top":
            return .top
        case "bottom":
            return .bottom
        default:
            return nil
        }
    }
}
