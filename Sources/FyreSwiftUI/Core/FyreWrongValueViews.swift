import SwiftUI
#if os(iOS) || os(visionOS)
import UIKit
#endif

/// Sits behind a control with a wrong value. It shows the message there, or says where the message has to go.
///
/// On a Mac, this is a popover. On an iPhone, an iPad and a Vision Pro, the first tap of the user would only close a
/// popover, and a popover of UIKit, which lets the tap through, would still keep a `DatePicker` or a `ColorPicker` from
/// opening. So there, the message is a view above the page. An Apple TV and an Apple Watch show an alert.
struct FyreWrongValueMarker: View {
    let node: FyreNode
    let wrongValue: FyreWrongValue

    @Environment(\.fyreAccessibilityFocus) private var accessibilityFocus
    #if os(macOS)
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @State private var isShown = false
    #elseif os(iOS) || os(visionOS)
    @Environment(\.fyreMessageLayer) private var layer
    /// Where the control was last, for when its view comes back.
    @State private var frame: CGRect?
    #endif

    var body: some View {
        SwiftUI.Color.clear
            .accessibilityHidden(true)
            .onAppear { if !node.choosesWithFocus { accessibilityFocus?.wrappedValue = node.id } }
            #if os(macOS)
            .popover(isPresented: $isShown, arrowEdge: .bottom) {
                FyreWrongValueText(message: wrongValue.message)
                    .contentShape(Rectangle())
                    .onTapGesture { isShown = false }
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { wrongValue.messageFrame = $0 }
                    .onDisappear { wrongValue.messageFrame = nil }
            }
            // Not right away: a list of a Mac may still be building the row.
            .task { isShown = true }
            // The user has clicked elsewhere, or the message itself.
            .onEveryChange(of: isShown) { if !isShown { session?.wrongValues.end() } }
            #elseif os(iOS) || os(visionOS)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                frame = $0
                wrongValue.frame = $0
            }
            .onAppear {
                wrongValue.layer = layer
                wrongValue.frame = frame
            }
            .onDisappear { wrongValue.frame = nil }
            #endif
    }
}

/// Gives a control that takes no text the keyboard focus, if it can have one, and tells the page.
///
/// A text field takes it with the focus that it has for the page.
struct FyreWrongValueFocus: ViewModifier {
    private let node: FyreNode
    private let wrongValue: FyreWrongValue?

    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @FocusState private var isFocused: Bool
    /// Whether the page has heard of the focus, so that it also hears when it goes.
    @State private var isTold = false

    /// Reads the element here, for ``NodeContent``. If `body` did, SwiftUI would follow the element once more.
    init(node: FyreNode) {
        self.node = node
        wrongValue = node.wrongValue
    }

    func body(content: Content) -> some View {
        content
            .focused($isFocused)
            .onEveryChange(of: wrongValue.map(ObjectIdentifier.init), initial: true) {
                guard !node.choosesWithFocus, wrongValue?.takeFocus() == true else { return }
                #if os(iOS) || os(visionOS)
                // The keyboard of a field that the user leaves goes, also if this control cannot have the focus.
                session?.window?.endEditing(true)
                #endif
                // Not right away: a list of a Mac may still be building the row.
                Task {
                    KeyboardFocus.move($isFocused, to: true, in: session)
                    isTold = true
                }
            }
            .onEveryChange(of: isFocused) {
                guard isTold, let session else { return }
                if isFocused {
                    if session.pendingFocusNodeID != node.id { session.setFocus(node.id) }
                } else if !session.wrongValues.isInAlert {
                    isTold = false
                    if session.pendingFocusNodeID == node.id { session.setFocus(nil) }
                }
            }
    }
}

/// The message at a wrong control. However large the text is, all of it is there.
private struct FyreWrongValueText: View {
    static let width: CGFloat = 300
    static let padding: CGFloat = 16

    let message: String
    var width = Self.width

    var body: some View {
        FyreNarrow(width: width) {
            SwiftUI.Text(verbatim: message)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.callout)
        .padding(.horizontal, Self.padding)
        .padding(.vertical, 10)
    }
}

/// Offers its view at most `width`. It takes what it needs of that.
private struct FyreNarrow: Layout {
    let width: CGFloat

    private func offer(_ proposal: ProposedViewSize) -> ProposedViewSize {
        ProposedViewSize(width: min(proposal.width ?? width, width), height: nil)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first?.sizeThatFits(offer(proposal)) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

#if os(iOS) || os(visionOS)
extension EnvironmentValues {
    /// The layer of ``FyreWrongValueLayer`` that the view is in.
    @Entry var fyreMessageLayer: UUID?
}

/// Draws the message at a wrong control above the page, or above what a style has opened.
struct FyreWrongValueLayer: ViewModifier {
    let session: FyreTabSession

    @State private var id = UUID()
    @Environment(\.layoutDirection) private var layoutDirection

    private var wrongValue: FyreWrongValue? {
        session.wrongValues.control?.wrongValue.flatMap { $0.layer == id ? $0 : nil }
    }

    func body(content: Content) -> some View {
        content
            .environment(\.fyreMessageLayer, id)
            .overlay {
                if let wrongValue, let frame = wrongValue.frame {
                    GeometryReader { geometry in
                        let origin = geometry.frame(in: .global).origin
                        let target = frame.offsetBy(dx: -origin.x, dy: -origin.y)
                        // A control that the user has scrolled away has no message on the screen.
                        if target.intersects(CGRect(origin: .zero, size: geometry.size)) {
                            FyreBubble(target: target, container: geometry.size) { width in
                                FyreWrongValueText(message: wrongValue.message, width: width)
                                    .environment(\.layoutDirection, layoutDirection)
                            } onPlaced: { wrongValue.messageFrame = $0 }
                            .onTapGesture { session.wrongValues.end() }
                            .onDisappear { wrongValue.messageFrame = nil }
                            .id(ObjectIdentifier(wrongValue))
                        }
                    }
                    // The frames are measured from the left.
                    .environment(\.layoutDirection, .leftToRight)
                }
            }
    }
}

/// A bubble with an arrow to `target`, below it, or above it if there is more room.
private struct FyreBubble<Content: View>: View {
    let target: CGRect
    let container: CGSize
    /// The width that its text can have.
    @ViewBuilder let content: (CGFloat) -> Content
    /// Where the bubble is now, in the coordinates of the window.
    let onPlaced: (CGRect) -> Void

    @State private var size = CGSize.zero

    var body: some View {
        let margin: CGFloat = 12
        let below = container.height - target.maxY
        let isBelow = size.height <= below - margin || below >= target.minY
        let x = max(min(target.midX - size.width / 2, container.width - margin - size.width), margin)
        // A very large text can be higher than the room on both sides. Then it covers the control.
        let y = max(min(isBelow ? target.maxY : target.minY - size.height, container.height - size.height), 0)
        let shape = FyreBubbleShape(arrowX: target.midX - x, isArrowAbove: isBelow)
        content(min(FyreWrongValueText.width, container.width - 2 * (margin + FyreWrongValueText.padding)))
            .fixedSize()
            .padding(isBelow ? .top : .bottom, FyreBubbleShape.arrowHeight)
            .modifier(FyreBubbleBackground(shape: shape))
            .contentShape(shape)
            // Its own size, which does not depend on where it stands. In the window, its place rounds the size a little, the
            // size then moves the place, and so on without end.
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { onPlaced($0) }
            // Not until its size is known.
            .opacity(size == .zero ? 0 : 1)
            .offset(x: x, y: y)
    }
}

/// The background of a popover, as the system draws it.
private struct FyreBubbleBackground: ViewModifier {
    let shape: FyreBubbleShape

    func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular, in: shape)
        } else {
            material(content)
        }
        #else
        material(content)
        #endif
    }

    private func material(_ content: Content) -> some View {
        content.background {
            shape.fill(.regularMaterial).shadow(color: .black.opacity(0.2), radius: 16, y: 4)
        }
    }
}

/// A rounded rectangle with an arrow on its top or bottom edge.
private struct FyreBubbleShape: Shape {
    static let arrowHeight: CGFloat = 10

    /// Where the arrow points, from the left edge.
    let arrowX: CGFloat
    let isArrowAbove: Bool

    func path(in rect: CGRect) -> Path {
        let body = CGRect(
            x: rect.minX, y: rect.minY + (isArrowAbove ? Self.arrowHeight : 0),
            width: rect.width, height: rect.height - Self.arrowHeight
        )
        let radius = min(14, body.height / 2)
        let half = Self.arrowHeight
        let tip = rect.minX + min(max(arrowX, radius + half), rect.width - radius - half)
        let base = isArrowAbove ? body.minY : body.maxY
        var arrow = Path()
        arrow.move(to: CGPoint(x: tip - half, y: base))
        arrow.addLine(to: CGPoint(x: tip, y: isArrowAbove ? rect.minY : rect.maxY))
        arrow.addLine(to: CGPoint(x: tip + half, y: base))
        arrow.closeSubpath()
        return Path(roundedRect: body, cornerRadius: radius, style: .continuous).union(arrow)
    }
}
#endif
