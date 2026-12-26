import SwiftUI

extension TextInputFormattingControlPlacement.Set: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        if case .array(let elements) = syntax {
            let places = elements.compactMap(TextInputFormattingControlPlacement.Set.init(syntax:))
            guard places.count == elements.count else { return nil }
            self = places.reduce(into: []) { $0.formUnion($1) }
            return
        }
        switch syntax.memberName(allowingBase: "TextInputFormattingControlPlacement.Set") {
        #if os(macOS)
        case "accessoryBar": self = .accessoryBar
        case "fontPanel": self = .fontPanel
        #endif
        #if os(iOS) || os(macOS) || os(visionOS)
        case "contextMenu": self = .contextMenu
        #endif
        #if os(iOS) || os(visionOS)
        case "inputAssistant": self = .inputAssistant
        #endif
        case "all": self = .all
        case "default": self = .default
        default: return nil
        }
    }
}
