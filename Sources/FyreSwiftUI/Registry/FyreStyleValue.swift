import SwiftUI

/// A type of Swift or SwiftUI that a style can write, such as the `Color` in `card(tint: .red)`.
///
/// A modifier of the app gets it from ``FyreArguments``. For a choice of your own, use an enum with a `String` as its raw value, which
/// does not need this protocol.
public protocol FyreStyleValue {}

// MARK: - Swift

extension Bool: FyreStyleValue {}
extension Int: FyreStyleValue {}
extension Double: FyreStyleValue {}
extension CGFloat: FyreStyleValue {}
extension String: FyreStyleValue {}
extension URL: FyreStyleValue {}
extension CGPoint: FyreStyleValue {}
extension CGSize: FyreStyleValue {}
extension Array: FyreStyleValue where Element: FyreStyleValue {}

// MARK: - Colors and Shapes

extension Color: FyreStyleValue {}
extension AnyShapeStyle: FyreStyleValue {}
extension Gradient: FyreStyleValue {}
extension Gradient.Stop: FyreStyleValue {}
extension AnyShape: FyreStyleValue {}
extension RoundedCornerStyle: FyreStyleValue {}
extension StrokeStyle: FyreStyleValue {}
extension FillStyle: FyreStyleValue {}
extension BlendMode: FyreStyleValue {}
extension ColorScheme: FyreStyleValue {}

// MARK: - Texts and Images

extension SwiftUI.Text: FyreStyleValue {}
extension SwiftUI.Image: FyreStyleValue {}
extension Font: FyreStyleValue {}
extension Font.Design: FyreStyleValue {}
extension Font.TextStyle: FyreStyleValue {}
extension Font.Weight: FyreStyleValue {}
extension Font.Width: FyreStyleValue {}
extension TextAlignment: FyreStyleValue {}
extension DynamicTypeSize: FyreStyleValue {}
extension SymbolRenderingMode: FyreStyleValue {}
extension SymbolVariants: FyreStyleValue {}

// MARK: - Layout

extension Alignment: FyreStyleValue {}
extension HorizontalAlignment: FyreStyleValue {}
extension VerticalAlignment: FyreStyleValue {}
extension UnitPoint: FyreStyleValue {}
extension Axis: FyreStyleValue {}
extension Axis.Set: FyreStyleValue {}
extension Edge.Set: FyreStyleValue {}
extension HorizontalEdge: FyreStyleValue {}
extension VerticalEdge: FyreStyleValue {}
extension EdgeInsets: FyreStyleValue {}
extension Angle: FyreStyleValue {}
extension ContentMode: FyreStyleValue {}
extension ControlSize: FyreStyleValue {}
extension LayoutDirection: FyreStyleValue {}
extension Visibility: FyreStyleValue {}

// MARK: - Motion

extension Animation: FyreStyleValue {}
extension AnyTransition: FyreStyleValue {}
@available(iOS 18.0, macOS 15.0, tvOS 18.0, watchOS 11.0, visionOS 26.0, *)
extension SensoryFeedback: FyreStyleValue {}

// MARK: - What a Page Has

extension FyreEventName: FyreStyleValue {}

/// Elements of the page in a place that a modifier of the app chooses.
///
/// For `card(badge: :new)`, these are the elements with `template="new"` in the one that has the style.
public struct FyreTemplate: View, FyreStyleValue, SyntaxConvertible {
    private let name: String
    /// The element that has the style, if it is no view. The environment only has the one of the view around it.
    private let element: FyreNode?

    nonisolated init?(syntax: ModifierExpr) { self.init(syntax: syntax, element: nil) }

    nonisolated init?(syntax: ModifierExpr, element: FyreNode?) {
        guard let name = ViewReference(syntax: syntax)?.reference else { return nil }
        self.name = name
        self.element = element
    }

    public var body: some View {
        if let element {
            ViewReference(reference: name).environment(element)
        } else {
            ViewReference(reference: name)
        }
    }
}
