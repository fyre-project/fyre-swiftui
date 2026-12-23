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
        // SwiftUI on iOS leaves an item out of its menu if it has this modifier.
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
            .onChange(of: isFocused) { page.wrappedValue = isFocused }
            .onAppear { if page.wrappedValue { isFocused = true } }
            .onChange(of: page.wrappedValue) { isFocused = page.wrappedValue }
    }
}

private struct FocusedEqualsBody<Content: View>: View {
    /// What the page wants. Setting it tells the page something else.
    let page: Binding<String?>
    let attribute: String
    let equals: String
    let content: Content
    @AccessibilityFocusState private var focus: String?
    @Environment(\.fyreDefaultFocusArea) private var area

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
            .onChange(of: focus) { page.wrappedValue = focus }
            .onAppear { if page.wrappedValue != nil { focus = page.wrappedValue } }
            .onChange(of: page.wrappedValue) { focus = page.wrappedValue }
    }

    /// `accessibilityDefaultFocus` around the element finds it by its value.
    @ViewBuilder
    private var inArea: some View {
        if let area, area.attribute == attribute {
            content.accessibilityFocused(area.focus, equals: equals)
        } else {
            content
        }
    }
}

extension NodeAttributeReference where Value == String? {
    /// `value` while the attribute has it, and else nothing. Setting it sends `change`, unless the page already has it so.
    @MainActor
    func focusBinding(equals value: String, node: FyreNode, session: FyreTabSession) -> Binding<String?> {
        let attribute = changeBinding(node: node, session: session, isFromUser: false)
        return Binding(
            get: { attribute.wrappedValue == value ? value : nil },
            set: { newValue in
                guard newValue != (attribute.wrappedValue == value ? value : nil) else { return }
                attribute.wrappedValue = newValue
            }
        )
    }
}

extension EnvironmentValues {
    /// Whether the elements are items of a menu, or of a control group that SwiftUI treats like one.
    @Entry var fyreIsInMenu = false
}
