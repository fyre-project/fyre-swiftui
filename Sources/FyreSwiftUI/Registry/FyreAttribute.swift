import Foundation
import SwiftUI

/// The attribute that says what the user has chosen, in a modifier of the app such as `chartXSelection(value: attr(day))`.
///
/// Only the page changes it. When the user chooses something else, tell the page with ``sendChange(to:in:)``. In the example, the page then writes
/// the new value into `day`, or it does not agree and leaves it as it is. So make the `Binding` that SwiftUI wants from both:
///
/// ```swift
/// struct RoadmapSelection: ViewModifier {
///     let chosen: FyreAttribute
///     @Environment(\.fyreContext) private var page
///
///     func body(content: Content) -> some View {
///         let day = chosen.text(in: page)
///         content.environment(\.chosenDay, Binding { day } set: { chosen.sendChange(to: $0, in: page) })
///     }
/// }
/// ```
///
/// A modifier gets it from ``FyreArguments``, and has to name the label of the argument when it is registered
/// (``FyreElementRegistry/registerViewModifier(_:isInherited:attributeLabels:_:)``).
public struct FyreAttribute: FyreStyleValue, SyntaxConvertible {
    private let attribute: NodeAttributeReference<String?>

    nonisolated init?(syntax: ModifierExpr) {
        guard let attribute = NodeAttributeReference<String?>(syntax: syntax) else { return nil }
        self.attribute = attribute
    }

    /// What the attribute says now, or `nil` if it is not there.
    ///
    /// Call this in the `body` of the modifier, with the page that is around it. SwiftUI then updates the modifier when the attribute changes.
    @MainActor
    public func text(in page: FyreRenderContext) -> String? {
        page.node.flatMap(attribute.text)
    }

    /// Tells the page what the user has chosen: it hears `change`, with the name of the attribute and `value` as JSON. A `Date` arrives in
    /// the form that ``FyreDateStrategy`` reads. Nothing changes until the page writes the attribute.
    ///
    /// Call this as often as SwiftUI sets the `Binding`. The page does not hear what the attribute says already, nor the same value twice.
    @MainActor
    public func sendChange(to value: (some Encodable)?, in page: FyreRenderContext) {
        guard let node = page.node, let session = page.session else { return }
        guard !session.drops("change", of: node, if: page.isFrozenSnapshot) else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(FyreDates(in: .current).write(date))
        }
        guard let data = try? encoder.encode(value) else { return }
        let json = String(decoding: data, as: UTF8.self)
        guard node.toldValues[attribute.attributeName] != json else { return }
        attribute.report(json: json, isInAttribute: Self.isSame(text(in: page), data), to: node, in: session, isFromUser: true)
    }

    // MARK: - Comparing

    /// Whether the text of an attribute says the same as a value in JSON, although one of them can be `5` and the other one `5.0`.
    private static func isSame(_ text: String?, _ json: Data) -> Bool {
        let value = try? JSONSerialization.jsonObject(with: json, options: .fragmentsAllowed)
        guard let text, !text.isEmpty else { return value is NSNull }
        if let value = value as? String { return isSame(text, value) }
        let known = try? JSONSerialization.jsonObject(with: Data(text.utf8), options: .fragmentsAllowed)
        return isSame(known, value)
    }

    private static func isSame(_ first: Any?, _ second: Any?) -> Bool {
        switch (first, second) {
        case (let first as String, let second as String):
            let dates = FyreDates(in: .current)
            return first == second || dates.read(first).map { $0 == dates.read(second) } == true
        case (let first as [Any], let second as [Any]):
            return first.count == second.count && zip(first, second).allSatisfy(isSame)
        default:
            return (first as? NSObject).map { $0 == second as? NSObject } == true
        }
    }
}
