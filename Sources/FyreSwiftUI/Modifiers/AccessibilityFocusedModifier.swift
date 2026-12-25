import SwiftUI
import FyreBridge

/// Connects the focus of VoiceOver with an attribute: `accessibilityFocused(attr(focus), equals: "error")`, or
/// `accessibilityFocused(attr(isFocused))`.
///
/// The page moves the focus with the attribute. When the user moves it, the element gets a `change` event.
public enum AccessibilityFocusedModifier: @unchecked Sendable {
    case focused(NodeAttributeReference<Bool>, technologies: AccessibilityTechnologies?)
    case focusedEquals(NodeAttributeReference<String?>, equals: String, technologies: AccessibilityTechnologies?)
}

extension AccessibilityFocusedModifier: RuntimeViewModifier {
    public static var baseName: String { "accessibilityFocused" }
    public static var attributeReferences: [String] { ["0"] }

    public init(syntax: ModifierCall) throws {
        let modifier = "AccessibilityFocusedModifier"
        try syntax.validateArguments(allowedLabels: ["equals", "technologies"], maxUnlabeled: 1, modifier: modifier)
        guard let binding = syntax.unlabeledArgument(at: 0),
              let isFocused = NodeAttributeReference<Bool>(syntax: binding.expression),
              let focus = NodeAttributeReference<String?>(syntax: binding.expression) else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "binding")
        }
        let technologies = try syntax.argument(named: "technologies").map {
            guard let technologies = AccessibilityTechnologies(syntax: $0.expression) else {
                throw ModifierParseError.invalidArgumentValue(
                    modifier: modifier, argument: "technologies", reason: "expected .voiceOver or .switchControl"
                )
            }
            return technologies
        }
        guard let equals = syntax.argument(named: "equals")?.expression else {
            self = .focused(isFocused, technologies: technologies)
            return
        }
        guard let value = equals.memberName ?? String(syntax: equals) else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: modifier, argument: "equals", reason: "expected member access or string literal"
            )
        }
        self = .focusedEquals(focus, equals: value, technologies: technologies)
    }

    public func body(content: Content) -> some View {
        AccessibilityFocusedBody(modifier: self, content: content)
    }
}

private struct AccessibilityFocusedBody<Content: View>: View {
    let modifier: AccessibilityFocusedModifier
    let content: Content

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot
    @Environment(\.fyreIsInMenu) private var isInMenu

    var body: some View {
        let isFrozen = isFrozenSnapshot || fyreContext.isFrozenSnapshot
        // See `fyreItemEnvironment`.
        if !isInMenu, let node = node ?? fyreContext.node, let session = session ?? fyreContext.session {
            switch modifier {
            case .focused(let reference, let technologies):
                IsFocusedBody(
                    page: reference.changeBinding(node: node, session: session, isFromUser: false).readOnly(isFrozen),
                    technologies: technologies,
                    content: content
                )
            case .focusedEquals(let reference, let equals, let technologies):
                FocusedEqualsBody(
                    page: reference.focusBinding(equals: equals, node: node, session: session).readOnly(isFrozen),
                    attribute: reference.attributeName,
                    equals: equals,
                    technologies: technologies,
                    content: content
                )
            }
        } else {
            content
        }
    }
}

private struct IsFocusedBody<Content: View>: View {
    /// What the page wants. Setting it tells the page something else.
    let page: Binding<Bool>
    let content: Content
    @AccessibilityFocusState private var isFocused: Bool

    init(page: Binding<Bool>, technologies: AccessibilityTechnologies?, content: Content) {
        self.page = page
        self.content = content
        _isFocused = technologies.map { AccessibilityFocusState(for: $0) } ?? AccessibilityFocusState()
    }

    var body: some View {
        content
            .accessibilityFocused($isFocused)
            .connect(Binding(get: { isFocused }, set: { isFocused = $0 }), with: page, nowhere: false)
    }
}

private struct FocusedEqualsBody<Content: View>: View {
    /// What the page wants. Setting it tells the page something else.
    let page: Binding<String?>
    let attribute: String
    let equals: String
    let content: Content
    @AccessibilityFocusState private var focus: String?
    @Environment(\.fyreAccessibilityFocusAreas) private var areas

    init(
        page: Binding<String?>, attribute: String, equals: String, technologies: AccessibilityTechnologies?, content: Content
    ) {
        self.page = page
        self.attribute = attribute
        self.equals = equals
        self.content = content
        _focus = technologies.map { AccessibilityFocusState(for: $0) } ?? AccessibilityFocusState()
    }

    var body: some View {
        inArea
            .accessibilityFocused($focus, equals: equals)
            .connect(Binding(get: { focus }, set: { focus = $0 }), with: page, nowhere: nil)
    }

    /// `accessibilityDefaultFocus` around the element finds it by its value.
    @ViewBuilder
    private var inArea: some View {
        if let area = areas[attribute] {
            content.accessibilityFocused(area, equals: equals)
        } else {
            content
        }
    }
}

extension View {
    /// Moves a focus where the page wants it, and tells the page when it moves by itself. `nowhere` is the value of both
    /// while nothing has the focus.
    func connect<Value: Equatable>(_ focus: Binding<Value>, with page: Binding<Value>, nowhere: Value) -> some View {
        self
            .onEveryChange(of: focus.wrappedValue) { _, newValue in
                if newValue == nowhere {
                    page.wrappedValue = newValue
                } else {
                    // As in `reportFocus`, the page hears last who gets the focus.
                    Task { if focus.wrappedValue == newValue { page.wrappedValue = newValue } }
                }
            }
            .onAppear { if page.wrappedValue != nowhere { focus.wrappedValue = page.wrappedValue } }
            .onEveryChange(of: page.wrappedValue) { focus.wrappedValue = page.wrappedValue }
    }
}

extension NodeAttributeReference where Value == String? {
    /// The value of the attribute, or nothing if it is empty. Setting it sends `change`, unless the page already has it so.
    @MainActor
    func focusBinding(node: FyreNode, session: FyreTabSession) -> Binding<String?> {
        focusBinding(node: node, session: session) { $0.isEmpty ? nil : $0 }
    }

    /// `value` while the attribute has it, and else nothing. Setting it sends `change`, unless the page already has it so.
    @MainActor
    func focusBinding(equals value: String, node: FyreNode, session: FyreTabSession) -> Binding<String?> {
        focusBinding(node: node, session: session) { $0 == value ? value : nil }
    }

    @MainActor
    private func focusBinding(
        node: FyreNode, session: FyreTabSession, focus: @escaping (String) -> String?
    ) -> Binding<String?> {
        Binding(
            get: { text(on: node).flatMap(focus) },
            set: { report($0, insteadOf: text(on: node).flatMap(focus), to: node, in: session, isFromUser: false) }
        )
    }
}

extension View {
    /// For elements from which SwiftUI makes items of its own, as in an alert or a menu. On iOS, it leaves out an item that is
    /// connected with the focus of VoiceOver.
    func fyreItemEnvironment() -> some View {
        environment(\.fyreIsInMenu, true).environment(\.fyreAccessibilityFocus, nil)
    }
}

extension EnvironmentValues {
    /// Whether SwiftUI makes items of the elements, as in a menu, or in a control group that it treats like one.
    @Entry var fyreIsInMenu = false
}
