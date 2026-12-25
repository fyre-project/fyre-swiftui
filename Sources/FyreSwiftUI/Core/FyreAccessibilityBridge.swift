import Foundation
import SwiftUI
import FyreBridge

// MARK: - Environment Keys

extension EnvironmentValues {
    @Entry var fyreAccessibilityFocus: AccessibilityFocusState<FyreNodeID?>.Binding? = nil
}

// MARK: - ARIA Live Politeness & Spec

/// Politeness level for WAI-ARIA live regions (`aria-live` and implicit `role="alert"` / `"status"`).
public enum FyreAriaLivePoliteness: String, Sendable, Equatable, Hashable {
    case off
    case polite
    case assertive
}

/// Child accessibility grouping strategy derived from WAI-ARIA `role`.
public enum FyreAccessibilityChildBehavior: Sendable, Equatable {
    case inherit
    case contain
    case combine
}

/// Parsed, equatable snapshot of DOM/ARIA accessibility attributes on a ``FyreNode``.
///
/// Computed only when attributes change on `FyreNode` so views without ARIA mutations
/// pay zero extra SwiftUI observation invalidations.
public struct FyreAccessibilitySpec: Sendable, Equatable {
    public static let empty = FyreAccessibilitySpec()

    /// `role` is no ARIA attribute on a button or a tab, and tells nothing new about the others.
    private static let elementsWithOwnRole: Set<String> = ["Button", "Tab", "Toggle", "Slider"]

    public let role: String?
    public let label: String?
    public let hint: String?
    public let hidden: Bool?
    public let headingLevel: Int?
    public let checked: String?
    public let selected: Bool?
    public let expanded: Bool?
    public let disabled: Bool?
    public let valueNow: String?
    public let valueMin: String?
    public let valueMax: String?
    public let valueText: String?
    public let livePoliteness: FyreAriaLivePoliteness

    public init(
        role: String? = nil,
        label: String? = nil,
        hint: String? = nil,
        hidden: Bool? = nil,
        headingLevel: Int? = nil,
        checked: String? = nil,
        selected: Bool? = nil,
        expanded: Bool? = nil,
        disabled: Bool? = nil,
        valueNow: String? = nil,
        valueMin: String? = nil,
        valueMax: String? = nil,
        valueText: String? = nil,
        livePoliteness: FyreAriaLivePoliteness = .off
    ) {
        self.role = role
        self.label = label
        self.hint = hint
        self.hidden = hidden
        self.headingLevel = headingLevel
        self.checked = checked
        self.selected = selected
        self.expanded = expanded
        self.disabled = disabled
        self.valueNow = valueNow
        self.valueMin = valueMin
        self.valueMax = valueMax
        self.valueText = valueText
        self.livePoliteness = livePoliteness
    }

    /// Parses WAI-ARIA and semantic accessibility attributes from a node's attribute map.
    public static func parse(from attributes: [String: String], tagName: String = "") -> FyreAccessibilitySpec {
        guard !attributes.isEmpty else { return .empty }

        func bool(_ name: String) -> Bool? {
            attributes[name].flatMap { FyreNode.parseBool($0, for: name, isPresence: false) }
        }
        let label = normalizedNonEmpty(attributes["aria-label"])
        // SwiftUI would give the label of a toolbar group to every item in it.
        let role = elementsWithOwnRole.contains(tagName) ? nil : normalizedNonEmpty(attributes["role"])?.lowercased()
            ?? (tagName == "ToolbarItemGroup" && label != nil ? "group" : nil)
        let hint = normalizedNonEmpty(attributes["aria-description"])
        let isDecoration = ["none", "presentation"].contains(role) && ["Image", "AsyncImage"].contains(tagName)
        let hidden = bool("aria-hidden") ?? (isDecoration ? true : nil)
        let checked = normalizedNonEmpty(attributes["aria-checked"])?.lowercased()
        let selected = bool("aria-selected")
        let expanded = bool("aria-expanded")
        let disabled = bool("aria-disabled")
        let valueNow = normalizedNonEmpty(attributes["aria-valuenow"])
        let valueMin = normalizedNonEmpty(attributes["aria-valuemin"])
        let valueMax = normalizedNonEmpty(attributes["aria-valuemax"])
        let valueText = normalizedNonEmpty(attributes["aria-valuetext"])

        let headingLevel: Int? = {
            guard let raw = normalizedNonEmpty(attributes["aria-level"]),
                  let parsed = Int(raw),
                  (1...6).contains(parsed)
            else {
                return nil
            }
            return parsed
        }()

        let livePoliteness: FyreAriaLivePoliteness = {
            if let rawLive = normalizedNonEmpty(attributes["aria-live"])?.lowercased() {
                switch rawLive {
                case "assertive": return .assertive
                case "polite": return .polite
                case "off": return .off
                default: break
                }
            }
            switch role {
            case "alert":
                return .assertive
            case "status", "log":
                return .polite
            default:
                return .off
            }
        }()

        if role == nil,
           label == nil,
           hint == nil,
           hidden == nil,
           headingLevel == nil,
           checked == nil,
           selected == nil,
           expanded == nil,
           disabled == nil,
           valueNow == nil,
           valueMin == nil,
           valueMax == nil,
           valueText == nil,
           livePoliteness == .off
        {
            return .empty
        }

        return FyreAccessibilitySpec(
            role: role,
            label: label,
            hint: hint,
            hidden: hidden,
            headingLevel: headingLevel,
            checked: checked,
            selected: selected,
            expanded: expanded,
            disabled: disabled,
            valueNow: valueNow,
            valueMin: valueMin,
            valueMax: valueMax,
            valueText: valueText,
            livePoliteness: livePoliteness
        )
    }

    /// What the other views of an element have to know when its first one has the rest, such as the cells of a row.
    var forOtherParts: FyreAccessibilitySpec {
        FyreAccessibilitySpec(hidden: hidden, disabled: disabled)
    }

    /// Whether any ARIA or semantic accessibility attribute is specified.
    public var hasExplicitSemantics: Bool {
        self != .empty
    }

    /// Whether there is anything for VoiceOver to know. `aria-disabled` and `aria-live` work without it.
    var describesElement: Bool {
        self != FyreAccessibilitySpec(disabled: disabled, livePoliteness: livePoliteness)
    }

    /// SwiftUI accessibility traits derived from `role` and `aria-selected`.
    public var resolvedTraits: AccessibilityTraits {
        var traits: AccessibilityTraits = []
        switch role {
        case "button", "menuitem", "tab":
            traits.formUnion(.isButton)
        case "link":
            traits.formUnion(.isLink)
        case "heading":
            traits.formUnion(.isHeader)
        case "img", "image":
            traits.formUnion(.isImage)
        case "searchbox":
            traits.formUnion(.isSearchField)
        case "tablist":
            traits.formUnion(.isTabBar)
        case "dialog", "alertdialog":
            traits.formUnion(.isModal)
        case "progressbar", "timer", "marquee":
            traits.formUnion(.updatesFrequently)
        default:
            break
        }

        if selected == true {
            traits.formUnion(.isSelected)
        }
        return traits
    }

    /// SwiftUI heading level derived from `role="heading"` and `aria-level="1"..."6"`.
    public var resolvedHeadingLevel: AccessibilityHeadingLevel? {
        guard role == "heading" || headingLevel != nil else { return nil }
        switch headingLevel {
        case 1: return .h1
        case 2: return .h2
        case 3: return .h3
        case 4: return .h4
        case 5: return .h5
        case 6: return .h6
        default: return role == "heading" ? .unspecified : nil
        }
    }

    /// Container child grouping strategy derived from `role`.
    public var childBehavior: FyreAccessibilityChildBehavior {
        switch role {
        case "group", "region", "form", "navigation", "main", "banner",
             "contentinfo", "complementary", "list", "listitem", "toolbar",
             "tablist", "tabpanel", "search", "dialog", "alertdialog", "menu":
            return .contain
        case "button", "link", "tab", "checkbox", "switch", "radio", "menuitem", "img", "image",
             "slider", "progressbar":
            return .combine
        default:
            return .inherit
        }
    }

    /// The state of a checkbox, a switch or a radio button: `true`, `false` or `mixed`.
    var toggleState: String? {
        guard ["checkbox", "switch", "radio"].contains(role) else { return nil }
        return ["true", "mixed"].contains(checked) ? checked : "false"
    }

    /// Where `aria-valuenow` lies between `aria-valuemin` and `aria-valuemax`, from 0 to 1.
    var valueFraction: Double? {
        let numbers = [valueNow, valueMin, valueMax].compactMap { $0.flatMap(Double.init) }.filter(\.isFinite)
        guard numbers.count == 3, numbers[1] < numbers[2] else { return nil }
        let now = min(max(numbers[0], numbers[1]), numbers[2])
        let fraction = (now - numbers[1]) / (numbers[2] - numbers[1])
        return fraction.isFinite ? fraction : nil
    }

    /// What VoiceOver says for `aria-valuetext`, `aria-valuenow` and `aria-expanded`. The words of the client are in
    /// `appLocale`.
    func resolvedValue(in appLocale: Locale) -> LocalizedStringResource? {
        let range: LocalizedStringResource? = if let valueText {
            "\(valueText)"
        } else if let valueFraction {
            "\(valueFraction, format: .percent.precision(.fractionLength(0)))"
        } else {
            valueNow.map { "\($0)" }
        }
        guard let expanded else { return range }
        let state = String(expanded ? .ofClient("Expanded") : .ofClient("Collapsed"), in: appLocale)
        return range.map { "\($0), \(state)" } ?? "\(state)"
    }

    private static func normalizedNonEmpty(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

extension LocalizedStringResource {
    /// A text of the client itself, in the language of the user.
    static func ofClient(_ text: String.LocalizationValue) -> LocalizedStringResource {
        LocalizedStringResource(text, bundle: .atURL(Bundle.module.bundleURL))
    }
}

extension String {
    /// A text in another language than that of the environment, where `SwiftUI.Text` would take that of the page.
    init(_ resource: LocalizedStringResource, in locale: Locale) {
        var resource = resource
        resource.locale = locale
        self.init(localized: resource)
    }
}

// MARK: - Live Region Announcement Dispatcher

/// Dispatches WAI-ARIA `aria-live` polite and assertive announcements through
/// `AccessibilityNotification.Announcement`.
@MainActor
public enum FyreAccessibilityAnnouncementDispatcher {
    /// Overridable sink used by automated tests to observe announcements deterministically.
    public static var onAnnounce: (@MainActor (_ text: String, _ politeness: FyreAriaLivePoliteness) -> Void)?

    /// Posts an accessibility announcement when `text` is non-empty and `politeness != .off`.
    public static func announce(_ text: String, politeness: FyreAriaLivePoliteness) {
        guard politeness != .off else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        onAnnounce?(trimmed, politeness)

        var attributed = AttributedString(trimmed)
        if politeness == .assertive {
            attributed.accessibilitySpeechAnnouncementPriority = .high
        }
        AccessibilityNotification.Announcement(attributed).post()
    }
}

// MARK: - Dynamic Type Scale

/// Maps SwiftUI `DynamicTypeSize` settings to continuous CSS `env(preferred-text-scale)` ratios
/// relative to Apple's default `.large` (17 pt body) baseline.
public enum FyreDynamicTypeScale {
    public static func scaleFactor(for dynamicTypeSize: DynamicTypeSize) -> Double {
        switch dynamicTypeSize {
        case .xSmall: return 14.0 / 17.0
        case .small: return 15.0 / 17.0
        case .medium: return 16.0 / 17.0
        case .large: return 1.0
        case .xLarge: return 19.0 / 17.0
        case .xxLarge: return 21.0 / 17.0
        case .xxxLarge: return 23.0 / 17.0
        case .accessibility1: return 28.0 / 17.0
        case .accessibility2: return 33.0 / 17.0
        case .accessibility3: return 40.0 / 17.0
        case .accessibility4: return 47.0 / 17.0
        case .accessibility5: return 53.0 / 17.0
        @unknown default: return 1.0
        }
    }
}

// MARK: - SwiftUI ARIA & VoiceOver Focus Bridge Modifier

/// Applies the ARIA attributes of an element as modifiers of SwiftUI.
///
/// Even without an attribute it is not nothing. For VoiceOver, a control inside is then as large as everything in the
/// modifier, with every background and border. So an element gets it with its first attribute, and keeps it from then on.
private struct FyreAccessibilityAttributes: ViewModifier {
    let node: FyreNode
    let spec: FyreAccessibilitySpec

    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext

    private var appLocale: Locale { (session ?? fyreContext.session)?.appLocale ?? .current }

    func body(content: Content) -> some View {
        applyChildBehavior(to: content).modifier(attributes)
    }

    @ViewBuilder
    private func applyChildBehavior(to view: Content) -> some View {
        switch spec.childBehavior {
        case .inherit:
            view
        case .contain:
            view.accessibilityElement(children: .contain)
        case .combine:
            view
                .overlay { NativeState(spec: spec) }
                .accessibilityElement(children: .combine)
        }
    }

    /// All attributes in one modifier. So its type stays the same when one of them comes or goes.
    private var attributes: AccessibilityAttachmentModifier {
        var view = SwiftUI.EmptyView().accessibilityAddTraits(spec.resolvedTraits)
        if let label = spec.label { view = view.accessibilityLabel(SwiftUI.Text(verbatim: label)) }
        if let hint = spec.hint { view = view.accessibilityHint(SwiftUI.Text(verbatim: hint)) }
        if let value = spec.resolvedValue(in: appLocale), spec.expanded == nil || !node.showsValueOfControl {
            view = view.accessibilityValue(SwiftUI.Text(value))
        }
        if let level = spec.resolvedHeadingLevel { view = view.accessibilityHeading(level) }
        if let hidden = spec.hidden { view = view.accessibilityHidden(hidden) }
        // As with `aria-invalid`, and a screen reader also says what is wrong.
        if let message = node.wrongValue?.message {
            let label = String(.ofClient("Invalid data"), in: appLocale)
            view = view.accessibilityCustomContent(
                SwiftUI.Text(verbatim: label), SwiftUI.Text(verbatim: message), importance: .high
            )
        }
        return view.modifier
    }
}

/// Applies the ARIA attributes of a control or a scroll view directly to it, inside its style.
///
/// The modifier is always there, because an attribute may come while somebody types. Here it does no harm: nothing but
/// the control is in it.
struct FyreControlAttributes: ViewModifier {
    /// Where somebody types or scrolls.
    private static let fieldsAndScrollViews: Set<String> = [
        "SecureField", "TextEditor", "TextField",
        "HSplitView", "List", "ScrollView", "TabView", "Table", "VSplitView",
    ]
    private static let otherControls: Set<String> = [
        "ColorPicker", "DatePicker", "Menu", "MultiDatePicker", "Picker", "Slider", "Stepper",
    ]

    let node: FyreNode

    static func isFieldOrScrollView(_ node: FyreNode) -> Bool { fieldsAndScrollViews.contains(node.tagName) }
    static func areOnControl(_ node: FyreNode) -> Bool {
        isFieldOrScrollView(node) || otherControls.contains(node.tagName)
    }

    func body(content: Content) -> some View {
        content.modifier(FyreAccessibilityAttributes(node: node, spec: node.accessibilitySpec))
    }
}

/// Bridges ``FyreNode/accessibilitySpec``, `aria-live` updates, and `@AccessibilityFocusState`
/// onto rendered `NodeView` elements without flipping SwiftUI structural identity.
@MainActor
struct FyreAccessibilityBridgeModifier: ViewModifier {
    let node: FyreNode
    let isFrozenSnapshot: Bool
    let isStructuralContainer: Bool
    /// Whether this is the first of the views that an element consists of. Only that one has its label.
    var isFirstPart = true

    @Environment(\.fyreAccessibilityFocus) private var accessibilityFocus

    @State private var lastAnnouncedLiveText: String?

    /// Whether the live region is there without an attribute too, so that the view stays the same when one comes.
    private var keepsState: Bool {
        !node.stateToKeep.isEmpty
    }

    func body(content: Content) -> some View {
        let spec = isFirstPart ? node.accessibilitySpec : node.accessibilitySpec.forOtherParts
        // An element that joins its children does not know that they are disabled.
        semantics(of: content, spec: spec).disabled(node.isDisabled)
    }

    @ViewBuilder
    private func semantics(of content: Content, spec: FyreAccessibilitySpec) -> some View {
        let base = applySemantics(to: content, spec: spec)
        let focused = applyVoiceOverFocus(to: base)
        applyLiveRegion(to: focused, spec: spec)
    }

    @ViewBuilder
    private func applySemantics(to content: Content, spec: FyreAccessibilitySpec) -> some View {
        if node.hasBeenDescribed, !FyreControlAttributes.areOnControl(node) {
            content.modifier(FyreAccessibilityAttributes(node: node, spec: spec))
        } else {
            content
        }
    }

    /// Lets a script move VoiceOver to the element.
    ///
    /// In a menu or a control group, SwiftUI on iOS leaves out a button that has this modifier. Those of the client go without
    /// it (`fyreItemEnvironment`), but an app can also put elements into its own. So an element only gets it with its first
    /// focus. A field or a scroll view always has it, because its view must stay the same.
    @ViewBuilder
    private func applyVoiceOverFocus<V: View>(to view: V) -> some View {
        if !isStructuralContainer, let binding = accessibilityFocus,
           node.hasHadFocus || FyreControlAttributes.isFieldOrScrollView(node)
        {
            view.accessibilityFocused(binding, equals: node.id)
        } else {
            view
        }
    }

    @ViewBuilder
    private func applyLiveRegion<V: View>(to view: V, spec: FyreAccessibilitySpec) -> some View {
        if spec.livePoliteness != .off || keepsState {
            let isQuiet = isFrozenSnapshot || spec.livePoliteness == .off
            let liveText = isQuiet ? "" : node.liveRegionAnnouncementText
            view
                .onAppear {
                    if !liveText.isEmpty, lastAnnouncedLiveText != liveText {
                        lastAnnouncedLiveText = liveText
                        FyreAccessibilityAnnouncementDispatcher.announce(
                            liveText,
                            politeness: spec.livePoliteness
                        )
                    }
                }
                .onEveryChange(of: liveText) { _, newValue in
                    guard !newValue.isEmpty, newValue != lastAnnouncedLiveText else { return }
                    lastAnnouncedLiveText = newValue
                    FyreAccessibilityAnnouncementDispatcher.announce(
                        newValue,
                        politeness: spec.livePoliteness
                    )
                }
        } else {
            view
        }
    }
}

/// Tells VoiceOver the state of an element as a control of SwiftUI does. Nobody can see or use it: the element that
/// joins it with its other children is the one that people use.
private struct NativeState: View {
    let spec: FyreAccessibilitySpec

    var body: some View {
        if let state = spec.toggleState {
            if hearsOfRepresentedToggle {
                SwiftUI.Color.clear.allowsHitTesting(false).accessibilityRepresentation { toggle(state) }
            } else {
                toggle(state).frame(width: 0, height: 0).clipped()
            }
        } else if spec.role == "progressbar", let fraction = spec.valueFraction {
            SwiftUI.Color.clear
                .allowsHitTesting(false)
                .accessibilityRepresentation { SwiftUI.ProgressView(value: fraction) }
        }
    }

    /// Before macOS 26, VoiceOver does not hear of a toggle that is only in a representation.
    private var hearsOfRepresentedToggle: Bool {
        #if os(macOS)
        if #unavailable(macOS 26) { return false }
        #endif
        return true
    }

    @ViewBuilder
    private func toggle(_ state: String) -> some View {
        let sources = Binding.constant([state != "false", state == "true"])
        let toggle = SwiftUI.Toggle("", sources: sources, isOn: \.self).labelsHidden().disabled(true)
        #if os(macOS)
        if spec.role == "switch" {
            toggle.toggleStyle(.button)
        } else {
            toggle.toggleStyle(.checkbox)
        }
        #else
        toggle.toggleStyle(.switch)
        #endif
    }
}
