import Foundation
import CoreGraphics
import SwiftUI
import FyreBridge

extension FyreElementRegistry {
    func registerBuiltInControlTextImageViews() {
        let validity = FyreStateAttribute.validity
        let fieldStates = validity + [FyreStateAttribute(.placeholder, "prompt")]
        registerView(
            "Button",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["role", "action", "disabled"],
                defaultAriaRole: "button",
                dispatchedEvents: ["click", "press"]
            )
        ) { Button(node: $0) }
        #if os(iOS) || os(visionOS)
        registerView(
            "EditButton",
            descriptor: FyreElementDescriptor(
                defaultAriaRole: "button",
                dispatchedEvents: ["click"]
            )
        ) { node in SystemControl(node: node) { EditButton(node: node) } }
        #endif
        #if os(iOS) || os(macOS) || os(visionOS)
        registerView(
            "PasteButton",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["disabled"],
                defaultAriaRole: "button",
                dispatchedEvents: ["paste"]
            )
        ) { node in SystemControl(node: node) { PasteButton(node: node) } }
        #endif
        // Has no attributes. It does what `renameAction` says, on the button or a view around it.
        registerView(
            "RenameButton",
            descriptor: FyreElementDescriptor(defaultAriaRole: "button")
        ) { node in SystemControl(node: node) { SwiftUI.RenameButton() } }
        registerView(
            "SignInWithAppleButton",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["type", "requestedScopes", "nonce", "state", "disabled"],
                defaultAriaRole: "button",
                dispatchedEvents: ["success", "failure"]
            )
        ) { node in SystemControl(node: node) { SignInWithAppleButtonView(node: node) } }
        registerView(
            "ContentUnavailableView",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["search", "image", "systemImage", "description"],
                defaultAriaRole: "status",
                templateSlots: ["label", "description", "actions"]
            )
        ) { ContentUnavailableView(node: $0) }
        #if !os(tvOS)
        registerView(
            "Gauge",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["value", "in", "min", "max", "lowerBound", "upperBound"],
                defaultAriaRole: "meter",
                templateSlots: ["label", "currentValueLabel", "minimumValueLabel", "maximumValueLabel"],
                jsProperties: ["value"]
            )
        ) { Gauge(node: $0) }
        #endif
        registerView(
            "ProgressView",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["value", "total", "max", "timerInterval:start", "timerIntervalStart", "timerInterval:end", "timerIntervalEnd", "countsDown"],
                defaultAriaRole: "progressbar",
                templateSlots: ["label", "currentValueLabel"]
            )
        ) { ProgressView(node: $0) }
        registerView(
            "Link",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["destination", "href", "disabled"],
                defaultAriaRole: "link",
                dispatchedEvents: ["click"]
            )
        ) { Link(node: $0) }
        #if !os(tvOS)
        registerView(
            "ShareLink",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["item", "items", "subject", "message"],
                defaultAriaRole: "button",
                templateSlots: ["label"],
                dispatchedEvents: ["click"]
            )
        ) { node in SystemControl(node: node) { ShareLink(node: node) } }
        registerView(
            "SharePreview",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["title", "item"],
                templateSlots: ["image", "icon"]
            )
        ) { _ in EmptyView() }
        #endif
        #if os(watchOS)
        registerView(
            "TextFieldLink",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["prompt", "value", "text", "disabled"],
                formAssociated: true,
                controlStateSchema: .text,
                valueAttributes: ["value", "text"],
                stateAttributes: fieldStates,
                defaultAriaRole: "textbox",
                jsProperties: ["value"],
                dispatchedEvents: ["input", "change"]
            )
        ) { node in SystemControl(node: node) { TextFieldLink(node: node) } }
        #endif
        #if !os(watchOS)
        registerView(
            "Menu",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["label", "title", "disabled"],
                defaultAriaRole: "menu",
                templateSlots: ["content", "label"]
            )
        ) { Menu(node: $0) }
        #endif
        #if !os(tvOS) && !os(watchOS)
        registerView(
            "ColorPicker",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["selection", "value", "color", "supportsOpacity", "disabled"],
                formAssociated: true,
                controlStateSchema: .color,
                valueAttributes: ["selection", "value", "color"],
                defaultValue: "#000000",
                stateAttributes: validity,
                defaultAriaRole: "button",
                jsProperties: ["selection"],
                dispatchedEvents: ["input", "change"]
            )
        ) { ColorPicker(node: $0) }
        #endif
        #if !os(tvOS)
        registerView(
            "DatePicker",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["selection", "value", "date", "displayedComponents", "start", "min", "end", "max", "disabled"],
                formAssociated: true,
                controlStateSchema: .date,
                valueAttributes: ["selection", "value", "date"],
                stateAttributes: validity,
                defaultAriaRole: "textbox",
                jsProperties: ["selection"],
                dispatchedEvents: ["input", "change"]
            )
        ) { DatePicker(node: $0) }
        #endif
        #if os(iOS) || os(visionOS)
        registerView(
            "MultiDatePicker",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["selection", "values", "value", "dates", "start", "min", "end", "max", "disabled"],
                formAssociated: true,
                controlStateSchema: .multiDate,
                valueAttributes: ["selection", "values", "value", "dates"],
                stateAttributes: validity,
                defaultAriaRole: "grid",
                jsProperties: ["selection"],
                dispatchedEvents: ["input", "change"]
            )
        ) { MultiDatePicker(node: $0) }
        #endif
        registerView(
            "Picker",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["selection", "value", "label", "title", "disabled"],
                formAssociated: true,
                controlStateSchema: .selection,
                valueAttributes: ["selection", "value"],
                stateAttributes: validity,
                defaultAriaRole: "listbox",
                templateSlots: ["content", "label"],
                jsProperties: ["selection", "selectedOptions"],
                dispatchedEvents: ["change"]
            )
        ) { Picker(node: $0) }
        #if !os(tvOS)
        registerView(
            "Slider",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["value", "in", "min", "max", "lowerBound", "upperBound", "step", "disabled"],
                formAssociated: true,
                controlStateSchema: .numeric,
                valueAttributes: ["value"],
                minAttributes: ["min", "lowerBound"],
                maxAttributes: ["max", "upperBound"],
                stepAttributes: ["step"],
                stateAttributes: validity,
                defaultAriaRole: "slider",
                templateSlots: ["label", "minimumValueLabel", "maximumValueLabel"],
                jsProperties: ["value"],
                dispatchedEvents: ["input", "change", "editingChanged"]
            )
        ) { Slider(node: $0) }
        #endif
        #if !os(tvOS)
        registerView(
            "Stepper",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["value", "min", "max", "lowerBound", "upperBound", "step", "disabled"],
                formAssociated: true,
                controlStateSchema: .numeric,
                valueAttributes: ["value"],
                minAttributes: ["min", "lowerBound"],
                maxAttributes: ["max", "upperBound"],
                stepAttributes: ["step"],
                stateAttributes: validity,
                defaultAriaRole: "spinbutton",
                jsProperties: ["value"],
                dispatchedEvents: ["input", "change", "increment", "decrement", "editingChanged"]
            )
        ) { Stepper(node: $0) }
        #endif
        registerView(
            "Toggle",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["isOn", "checked", "disabled"],
                formAssociated: true,
                controlStateSchema: .checked,
                valueAttributes: ["isOn", "checked"],
                presenceAttributes: ["checked"],
                stateAttributes: validity,
                defaultAriaRole: "switch",
                jsProperties: ["isOn"],
                dispatchedEvents: ["input", "change"]
            )
        ) { Toggle(node: $0) }
        registerView(
            "Label",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["systemImage", "image"],
                templateSlots: ["title", "icon"]
            )
        ) { Label(node: $0) }
        registerView(
            "SecureField",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["value", "text", "prompt", "disabled"],
                formAssociated: true,
                controlStateSchema: .text,
                valueAttributes: ["value", "text"],
                valueIsSecret: true,
                stateAttributes: fieldStates,
                defaultAriaRole: "textbox",
                jsProperties: ["value"],
                jsMethods: ["focus", "blur"],
                dispatchedEvents: ["input", "change", "submit", "focus", "blur"]
            )
        ) { SecureField(node: $0).modifier(FyreToolbarFocus()) }
        #if !os(tvOS) && !os(watchOS)
        registerView(
            "TextEditor",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["value", "text", "rich", "format", "disabled"],
                formAssociated: true,
                controlStateSchema: .text,
                valueAttributes: ["value", "text"],
                stateAttributes: validity,
                selectionStartAttribute: "selectionStart",
                selectionEndAttribute: "selectionEnd",
                defaultAriaRole: "textbox",
                jsProperties: ["value", "selectionStart", "selectionEnd"],
                jsMethods: ["focus", "blur"],
                dispatchedEvents: ["input", "change", "selectionchange", "focus", "blur"]
            )
        ) { TextEditor(node: $0).modifier(FyreToolbarFocus()) }
        #endif
        // SwiftUI has no selection of a text field on Apple TV and Apple Watch, and none of a `<SecureField>` anywhere.
        #if os(tvOS) || os(watchOS)
        let selectionProperties: [String] = []
        let selectionEvents: [String] = []
        #else
        let selectionProperties = ["selectionStart", "selectionEnd"]
        let selectionEvents = ["selectionchange"]
        #endif
        registerView(
            "TextField",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["value", "text", "prompt", "axis", "format", "currencyCode", "nameStyle", "disabled"],
                formAssociated: true,
                controlStateSchema: .text,
                valueAttributes: ["value", "text"],
                stateAttributes: fieldStates,
                selectionStartAttribute: selectionProperties.first ?? "",
                selectionEndAttribute: selectionProperties.last ?? "",
                defaultAriaRole: "textbox",
                jsProperties: ["value"] + selectionProperties,
                jsMethods: ["focus", "blur"],
                dispatchedEvents: ["input", "change", "submit", "focus", "blur"] + selectionEvents
            )
        ) { TextField(node: $0).modifier(FyreToolbarFocus()) }
        registerView(
            "Text",
            contextSpecificModifiers: true,
            descriptor: FyreElementDescriptor(
                observedAttributes: ["content", "verbatim", "markdown", "date", "date:start", "dateStart", "date:end", "dateEnd", "dateStyle", "value", "format", "currencyCode", "nameStyle"],
                defaultAriaRole: "text"
            )
        ) { TextView(node: $0) }
        registerView(
            "FontFace",
            descriptor: FyreElementDescriptor(
                observedAttributes: ["family", "src", "weight", "fontStyle", "font-style", "display"],
                dispatchedEvents: ["load", "error"]
            )
        ) { _ in FontFaceView() }
        registerView(
            "Image",
            contextSpecificModifiers: true,
            descriptor: FyreElementDescriptor(
                observedAttributes: ["systemName", "name", "variableValue", "decorative"],
                defaultAriaRole: "img"
            )
        ) { ImageView(node: $0) }
        registerView(
            "AsyncImage",
            contextSpecificModifiers: true,
            descriptor: FyreElementDescriptor(
                observedAttributes: ["url", "src", "scale"],
                defaultAriaRole: "img",
                templateSlots: ["phase.empty", "phase.success", "phase.failure"]
            )
        ) { AsyncImage(node: $0) }
    }
}

// MARK: - Shared Control Helpers

extension FyreStateAttribute {
    /// What a page says about a value that the user enters, for `:invalid`.
    static let validity = [FyreStateAttribute(.required, "required"), FyreStateAttribute(.invalid, "invalid")]
}

struct FyreControlParseError: Error {}

enum FyreControlHelpers {
    @MainActor
    static let jsonDecoder = JSONDecoder()

    @MainActor
    static func isDisabled(_ node: FyreNode) -> Bool {
        node.isDisabled
    }

    @MainActor
    static func activate(
        _ node: FyreNode,
        session: FyreTabSession?,
        fyreContext: FyreRenderContext = .detached,
        isFrozenSnapshot: Bool
    ) {
        guard !isFrozenSnapshot && !fyreContext.isFrozenSnapshot else { return }
        if let activeSession = session ?? fyreContext.session {
            activeSession.activate(node.id)
        } else {
            fyreContext.withNode(node).activate(node.id)
        }
    }

    @MainActor
    static func editControl(
        _ node: FyreNode,
        state: FyreControlState,
        isFinal: Bool = true,
        session: FyreTabSession?,
        fyreContext: FyreRenderContext = .detached,
        isFrozenSnapshot: Bool
    ) {
        guard !isFrozenSnapshot && !fyreContext.isFrozenSnapshot else { return }
        if let activeSession = session ?? fyreContext.session {
            activeSession.editControl(node.id, state: state, isFinal: isFinal)
        } else {
            fyreContext.withNode(node).editControl(node.id, state: state, isFinal: isFinal)
        }
    }

    /// Keeps and sends the text that a text control has written to its binding.
    @MainActor
    static func editText(
        _ node: FyreNode,
        text: String,
        selection: Range<Int>? = nil,
        authoritative: String,
        draftState: FyreTextDraftState,
        session: FyreTabSession?,
        fyreContext: FyreRenderContext,
        isFrozenSnapshot: Bool
    ) {
        // On a Mac, the page knows a word before SwiftUI hands it over. So a covered control may take it, too.
        guard text != authoritative else { return draftState.syncFromAuthoritative(text) }
        guard !isFrozenSnapshot && !fyreContext.isFrozenSnapshot else { return }
        let isEdit = draftState.applyLocalEdit(
            text,
            authoritative: authoritative,
            isDisabled: isDisabled(node)
        )
        guard isEdit else { return }
        editControl(
            node,
            state: .text(value: text, selectionStart: selection?.lowerBound, selectionEnd: selection?.upperBound),
            isFinal: false,
            session: session,
            fyreContext: fyreContext,
            isFrozenSnapshot: isFrozenSnapshot
        )
    }

    @MainActor
    static func dispatchCustomEvent(
        _ node: FyreNode,
        name: String,
        detail: [String: Any],
        isFromUser: Bool,
        session: FyreTabSession?,
        fyreContext: FyreRenderContext,
        isFrozenSnapshot: Bool
    ) {
        guard !isFrozenSnapshot && !fyreContext.isFrozenSnapshot else { return }
        if let activeSession = session ?? fyreContext.session {
            activeSession.dispatchCustomEvent(node.id, name: name, detail: detail, isFromUser: isFromUser)
        } else {
            fyreContext.withNode(node).dispatchCustomEvent(node.id, name: name, detail: detail, isFromUser: isFromUser)
        }
    }

    @MainActor
    static func navigate(
        _ node: FyreNode,
        to url: URL,
        session: FyreTabSession?,
        fyreContext: FyreRenderContext,
        isFrozenSnapshot: Bool
    ) {
        guard !isFrozenSnapshot && !fyreContext.isFrozenSnapshot else { return }
        if let activeSession = session ?? fyreContext.session {
            activeSession.lastUsedNode = node
            activeSession.navigate(to: url)
        } else {
            fyreContext.withNode(node).navigate(to: url)
        }
    }

    /// The address of the page with `node`. Other addresses on it are relative to this one, and what it loads is only
    /// there for pages of the same origin.
    @MainActor
    static func pageURL(of node: FyreNode, in session: FyreTabSession?) -> URL? {
        session?.tabShowingScreen?.pageURL ?? session?.pageURL(of: node)
    }

    /// What the client keeps for the page with `node`.
    @MainActor
    static func files(of node: FyreNode?, in session: FyreTabSession?) -> FyrePageFiles? {
        session?.tabShowingScreen?.pageFiles ?? node.flatMap { session?.files(ofPageWith: $0) }
    }

    /// The fonts that the page with `node` can use. Without a page, only the app has some.
    @MainActor
    static func fonts(of node: FyreNode?, in session: FyreTabSession?, engine: FyreEngine?) -> FyrePageFonts? {
        files(of: node, in: session)?.fonts ?? (engine ?? session?.engine).map { FyrePageFonts($0.fontRegistry) }
    }
}

/// Gives a text control the keyboard when the page wants it to, or takes it away. The tab hears which one has it.
///
/// A page that comes back does not know that one of its fields still has the keyboard, so it is told.
struct FyrePageFocus: ViewModifier {
    let node: FyreNode
    let session: FyreTabSession?
    let isFrozen: Bool
    let isFocused: FocusState<Bool>.Binding

    func body(content: Content) -> some View {
        content
            .onChange(of: isFrozen ? nil : session?.store.focusedNodeID) { _, focusedNodeID in
                guard !isFrozen else { return }
                let shouldFocus = !node.isDisabled && focusedNodeID == node.id
                if isFocused.wrappedValue != shouldFocus {
                    isFocused.wrappedValue = shouldFocus
                }
            }
            // Also while the page is frozen: a control that is covered has lost the keyboard.
            .onChange(of: isFocused.wrappedValue ? node.id : nil) { oldID, newID in
                if let oldID { session?.noteTextControl(oldID, hasFocus: false) }
                if let newID {
                    session?.noteTextControl(newID, hasFocus: true)
                    node.bringBackSelection(in: session)
                }
            }
            .onReturn(to: node, isFrozen: isFrozen) {
                // A page that the next one replaces can also be told that it comes back, for a moment.
                guard isFocused.wrappedValue, let store = session?.store, store.node(for: node.id) === node else { return }
                node.bringBackSelection(in: session)
                if store.focusedNodeID == nil { session?.setFocus(node.id) }
            }
    }
}

/// Lets a text control in a toolbar have the focus, and say so.
///
/// On a Mac, SwiftUI runs what a toolbar item shows as a part of the page, up to the first container. A `FocusState` out
/// there does not know the toolbar. So a text control gets a container around itself.
struct FyreToolbarFocus: ViewModifier {
    #if os(macOS)
    @Environment(\.fyreIsInToolbar) private var isInToolbar

    func body(content: Content) -> some View {
        if isInToolbar { SwiftUI.HStack { content } } else { content }
    }
    #else
    func body(content: Content) -> some View { content }
    #endif
}

/// Changes whenever the page has a text for a text control.
struct FyrePageText: Equatable {
    private let text: String
    private let instanceID: UInt64
    private let revision: UInt64

    @MainActor
    init(_ text: String, of node: FyreNode) {
        self.text = text
        instanceID = node.instanceID
        revision = node.serverControlSyncRevision
    }
}

/// What a text control shows: what the user has typed, until the page has another text.
/// ``FyreNodeStore`` has already dropped the texts that answer an older edit.
///
/// It is an object, because the views in a row of a form or a list can update before the view that the row comes from. A
/// `State` then still gives them the text from before, and SwiftUI would take back what the user has just typed.
@MainActor
@Observable
final class FyreTextDraftState {
    @ObservationIgnored private let _$observationRegistrar = FyreObservationRegistrar()

    private(set) var draftText: String?

    func displayedText(authoritative: String) -> String {
        draftText ?? authoritative
    }

    /// Takes over the text of the page before the control shows it the first time, without telling anyone. If a `TextEditor`
    /// updated again right after it has appeared, its row on iOS would be higher than in an app.
    func start(with text: String) {
        if _draftText == nil { _draftText = text }
    }

    func syncFromAuthoritative(_ text: String) {
        draftText = text
    }

    /// Records a local edit from SwiftUI `Binding.set`.
    /// Returns `true` when the edit should be dispatched to `session.editControl`.
    func applyLocalEdit(_ newValue: String, authoritative: String, isDisabled: Bool) -> Bool {
        guard !isDisabled else { return false }
        // When the text of the page changes, SwiftUI can write back the text that was there before.
        guard newValue != displayedText(authoritative: authoritative) else { return false }
        draftText = newValue
        return true
    }
}

/// Applies `node.style` and node/context environment
/// on structural elements rendered directly without an enclosing `NodeView`
/// (such as `<ToolbarItem>`, `<ToolbarItemGroup>`, `<ToolbarTitleMenu>`, `<Tab>`, and `<Picker>` sections).
@MainActor
struct FyreUnwrappedElementModifier: ViewModifier {
    let node: FyreNode
    /// Whether what the element shows also gets its ARIA attributes, and is disabled with it.
    var appliesAttributes = true

    @Environment(ModifierParser.self) private var modifierParser: ModifierParser?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    private var activeSession: FyreTabSession? {
        session ?? fyreContext.session
    }

    private var activeModifierParser: ModifierParser? {
        modifierParser ?? fyreContext.modifierParser ?? activeSession?.engine.modifierParser
    }

    private var modifierCollection: ModifierCollection {
        guard node.hasEffectiveStyle else {
            return .empty
        }
        let parsed = activeModifierParser?.parse(for: node)
            ?? ModifierParser.parseStatic(for: node)
        if parsed.hasIssues {
            FyreDiagnostics.reportModifierIssues(parsed, style: node.effectiveStyleDescription, on: node, session: activeSession)
        }
        let ofElement = parsed.allAsViewModifiers.modifiers.filter {
            !(($0.modifier as? any FyreElementModifier).map { type(of: $0).tagNames.contains(node.tagName) } ?? false)
        }
        return ofElement.count == parsed.allAsViewModifiers.modifiers.count
            ? parsed.allAsViewModifiers
            : ModifierCollection(modifiers: ofElement)
    }

    func body(content: Content) -> some View {
        let frozen = isFrozenSnapshot || fyreContext.isFrozenSnapshot
        let boundContext: FyreRenderContext = if fyreContext.isAttached {
            fyreContext.withNode(node).withFrozenSnapshot(frozen)
        } else {
            FyreRenderContext(
                session: activeSession,
                node: node,
                namespace: fyreContext.namespace,
                isFrozenSnapshot: frozen
            )
        }

        let styled = content
            .modifier(modifierCollection.on(node))
            .environment(node)
            .environment(\.fyreContext, boundContext)
        if appliesAttributes {
            styled
                .modifier(FyreAccessibilityBridgeModifier(
                    node: node,
                    isFrozenSnapshot: frozen,
                    isStructuralContainer: true
                ))
        } else {
            styled
        }
    }
}

// MARK: - Numeric Parsing Utilities

enum FyreNumberParsing {
    private static func isHexFloatLiteral(_ trimmed: String) -> Bool {
        var slice = trimmed[...]
        if slice.first == "+" || slice.first == "-" {
            slice = slice.dropFirst()
        }
        return slice.hasPrefix("0x") || slice.hasPrefix("0X")
    }

    static func parseDouble(_ raw: String?) -> Double? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !isHexFloatLiteral(trimmed),
              let value = Double(trimmed),
              value.isFinite else {
            return nil
        }
        return value
    }

    static func parseFiniteCGFloat(_ raw: String?) -> CGFloat? {
        parseDouble(raw).map(CGFloat.init(limiting:))
    }

    static func parseNonNegativeCGFloat(_ raw: String?) -> CGFloat? {
        guard let value = parseDouble(raw), value >= 0 else { return nil }
        return CGFloat(limiting: value)
    }

    /// Parses a finite decimal `Double` attribute on `node`, emitting `FYRE-ATTR-001`
    /// if the attribute is present, non-empty, and invalid (e.g. `NaN`, `inf`, hex float, or non-numeric).
    @MainActor
    static func parseFiniteDouble(
        node: FyreNode,
        attribute: String,
        session: FyreTabSession?
    ) -> Double? {
        guard let raw = node.attributeValue(for: attribute) else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let value = parseDouble(trimmed) {
            return value
        }

        FyreDiagnostics.emit(
            code: .attr001,
            message: "Ignored invalid numeric attribute \(attribute)=\"\(trimmed)\" (expected a finite decimal number).",
            hint: "Provide a finite decimal number for '\(attribute)' instead of '\(trimmed)'.",
            node: node,
            session: session,
            dedupeKey: "attr-num:\(node.id):\(attribute):\(trimmed)",
            deferSessionRecord: true
        )
        return nil
    }

    /// Parses a finite non-negative `CGFloat` attribute on `node`, emitting `FYRE-ATTR-001`
    /// when invalid or negative.
    @MainActor
    static func parseNonNegativeCGFloat(
        node: FyreNode,
        attribute: String,
        session: FyreTabSession?,
        clampNegativeToZero: Bool = false
    ) -> CGFloat? {
        guard let value = parseFiniteDouble(node: node, attribute: attribute, session: session) else {
            return nil
        }
        if value < 0 {
            FyreDiagnostics.emit(
                code: .attr001,
                message: clampNegativeToZero
                    ? "Clamped negative attribute \(attribute)=\"\(value)\" to 0 (must be >= 0)."
                    : "Ignored negative attribute \(attribute)=\"\(value)\" (must be >= 0).",
                hint: "Provide a non-negative value (>= 0) for '\(attribute)'.",
                node: node,
                session: session,
                dedupeKey: "attr-nonneg:\(node.id):\(attribute):\(value)",
                deferSessionRecord: true
            )
            return clampNegativeToZero ? 0 : nil
        }

        return CGFloat(limiting: value)
    }
}

// MARK: - Date Parsing Utilities

enum FyreDateParsing {
    private static let fractionalISO8601Style = Date.ISO8601FormatStyle(
        includingFractionalSeconds: true,
        timeZone: .gmt
    )
    private static let standardISO8601Style = Date.ISO8601FormatStyle(
        includingFractionalSeconds: false,
        timeZone: .gmt
    )

    /// Gregorian calendar pinned to the current local time zone and POSIX locale so
    /// ISO-8601 `yyyy-MM-dd` dates never drift under non-Gregorian user calendars
    /// (e.g. Buddhist, Japanese, or Islamic).
    static var gregorianLocalCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = Calendar.current.timeZone
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    /// Reads a day (`2026-12-24`), or a day and a time (`2026-12-24T18:30:00Z`). The seconds, their
    /// fraction and the time zone can be missing. A time without a zone is in UTC, and a day starts at
    /// midnight where the user is. A space in place of the `T` is fine, and so are a small `t` and `z`.
    static func parseISO8601DateTime(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        var normalized = trimmed
        if normalized.count >= 11 {
            let idx = normalized.index(normalized.startIndex, offsetBy: 10)
            let sep = normalized[idx]
            if sep == " " || sep == "t" {
                normalized.replaceSubrange(idx...idx, with: "T")
            }
        }
        if normalized.contains("T"), normalized.hasSuffix("z") {
            let lastIdx = normalized.index(before: normalized.endIndex)
            normalized.replaceSubrange(lastIdx...lastIdx, with: "Z")
        }
        // The format styles need seconds, so `T18:30` becomes `T18:30:00`.
        if normalized.count >= 16, normalized.dropFirst(16).first != ":" {
            normalized.insert(contentsOf: ":00", at: normalized.index(normalized.startIndex, offsetBy: 16))
        }

        if let date = try? fractionalISO8601Style.parse(normalized) {
            return date
        }

        if let date = try? standardISO8601Style.parse(normalized) {
            return date
        }

        if normalized.contains("T"), !hasTimezoneSuffix(normalized) {
            let utcString = normalized + "Z"
            if let date = try? fractionalISO8601Style.parse(utcString) {
                return date
            }
            if let date = try? standardISO8601Style.parse(utcString) {
                return date
            }
        }

        // Only fall back to local calendar date when the string is an exact 10-char `yyyy-MM-dd`.
        if normalized.count == 10,
           let components = parseCalendarDateComponents(normalized),
           let date = gregorianLocalCalendar.date(from: components) {
            return date
        }

        return nil
    }

    /// Formats a `Date` as an ISO-8601 UTC string (e.g. `2023-03-14T15:19:26Z`).
    static func formatISO8601DateTime(_ date: Date) -> String {
        standardISO8601Style.format(date)
    }

    /// Parses an exact 10-character `yyyy-MM-dd` date string into Gregorian `DateComponents`
    /// compatible with `SwiftUI.MultiDatePicker`, rejecting impossible dates such as `2024-02-31`
    /// or `2023-02-29`.
    static func parseCalendarDateComponents(_ raw: String) -> DateComponents? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == 10 else { return nil }

        let parts = trimmed.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3,
              parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              parts[0].allSatisfy({ $0.isASCII && $0.isNumber }),
              parts[1].allSatisfy({ $0.isASCII && $0.isNumber }),
              parts[2].allSatisfy({ $0.isASCII && $0.isNumber }),
              let year = Int(parts[0]),
              let month = Int(parts[1]), (1...12).contains(month),
              let day = Int(parts[2]), (1...31).contains(day) else {
            return nil
        }

        let calendar = gregorianLocalCalendar
        guard let date = calendar.date(from: DateComponents(calendar: calendar, year: year, month: month, day: day)) else {
            return nil
        }
        let resolved = calendar.dateComponents([.calendar, .era, .year, .month, .day], from: date)
        guard resolved.year == year, resolved.month == month, resolved.day == day else {
            return nil
        }
        return resolved
    }

    /// Parses a date bound for `MultiDatePicker` (exact `yyyy-MM-dd` in local Gregorian calendar,
    /// or full ISO-8601 timestamp preserving time and timezone).
    static func parseCalendarDate(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.count == 10 {
            guard let components = parseCalendarDateComponents(trimmed) else {
                return nil
            }
            return gregorianLocalCalendar.date(from: components)
        }
        return parseISO8601DateTime(trimmed)
    }

    /// Formats `DateComponents` into Gregorian ISO-8601 `yyyy-MM-dd`.
    static func formatCalendarDate(_ components: DateComponents) -> String? {
        let gregorian = gregorianLocalCalendar
        if let sourceCalendar = components.calendar, sourceCalendar.identifier != .gregorian {
            if let date = sourceCalendar.date(from: components) {
                let resolved = gregorian.dateComponents([.year, .month, .day], from: date)
                if let year = resolved.year, let month = resolved.month, let day = resolved.day {
                    return String(format: "%04d-%02d-%02d", year, month, day)
                }
            }
            return nil
        }
        if let year = components.year, let month = components.month, let day = components.day {
            return String(format: "%04d-%02d-%02d", year, month, day)
        }
        if let date = (components.calendar ?? gregorian).date(from: components) {
            let resolved = gregorian.dateComponents([.year, .month, .day], from: date)
            if let year = resolved.year, let month = resolved.month, let day = resolved.day {
                return String(format: "%04d-%02d-%02d", year, month, day)
            }
        }
        return nil
    }

    private static func hasTimezoneSuffix(_ isoString: String) -> Bool {
        guard let tIndex = isoString.firstIndex(of: "T") else { return false }
        let timePart = isoString[isoString.index(after: tIndex)...]
        return timePart.hasSuffix("Z") || timePart.hasSuffix("z")
            || timePart.contains("+") || timePart.contains("-")
    }
}

// MARK: - CSS Color Parsing Utilities

enum FyreCSSColor {
    /// Parses CSS hex (`#RGB`, `#RGBA`, `#RRGGBB`, `#RRGGBBAA`), `rgb()`, `rgba()`,
    /// `hsl()`, `hsla()`, or unified named CSS/SwiftUI colors into normalized sRGB RGBA components,
    /// or `nil` if invalid.
    static func parseRGBA(from cssValue: String) -> (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat)? {
        let trimmed = cssValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lower = trimmed.lowercased()

        if lower.hasPrefix("#") {
            return parseHex(String(lower.dropFirst()))
        } else if lower.hasPrefix("rgb(") || lower.hasPrefix("rgba(") {
            return parseRGBFunction(lower)
        } else if lower.hasPrefix("hsl(") || lower.hasPrefix("hsla(") {
            return parseHSLFunction(lower)
        } else if let named = namedColorRGBA(for: lower) {
            return named
        } else {
            return parseHex(lower)
        }
    }

    /// Looks up a lowercased CSS or `system-*` named color in normalized sRGB RGBA.
    static func namedColorRGBA(for lowercasedName: String) -> (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat)? {
        let key = lowercasedName.hasPrefix("system-")
            ? String(lowercasedName.dropFirst(7))
            : lowercasedName
        return namedColors[key]
    }

    /// Parses CSS hex (`#RGB`, `#RGBA`, `#RRGGBB`, `#RRGGBBAA`), `rgb()`, `rgba()`,
    /// or basic named CSS colors into an sRGB `CGColor` (falling back to opaque black on invalid input).
    static func cgColor(from cssValue: String, supportsOpacity: Bool = true) -> CGColor {
        let rgba = parseRGBA(from: cssValue) ?? (0, 0, 0, 1)
        let alpha = supportsOpacity ? clamp(rgba.3) : 1.0
        return CGColor(
            srgbRed: clamp(rgba.0),
            green: clamp(rgba.1),
            blue: clamp(rgba.2),
            alpha: alpha
        )
    }

    /// Serializes a `CGColor` into CSS `#RRGGBB` or `#RRGGBBAA`.
    static func cssValue(from color: CGColor, supportsOpacity: Bool) -> String {
        let targetSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let converted = color.converted(to: targetSpace, intent: .defaultIntent, options: nil) ?? color
        guard let components = converted.components, !components.isEmpty else {
            return "#000000"
        }

        let r: CGFloat
        let g: CGFloat
        let b: CGFloat
        let a: CGFloat

        if components.count >= 3 {
            r = clamp(components[0])
            g = clamp(components[1])
            b = clamp(components[2])
            a = components.count >= 4 ? clamp(components[3]) : clamp(converted.alpha)
        } else {
            let gray = clamp(components[0])
            r = gray
            g = gray
            b = gray
            a = components.count >= 2 ? clamp(components[1]) : clamp(converted.alpha)
        }

        let ri = Int((r * 255.0).rounded())
        let gi = Int((g * 255.0).rounded())
        let bi = Int((b * 255.0).rounded())
        let ai = Int((a * 255.0).rounded())

        if supportsOpacity && ai < 255 {
            return String(format: "#%02X%02X%02X%02X", ri, gi, bi, ai)
        } else {
            return String(format: "#%02X%02X%02X", ri, gi, bi)
        }
    }

    static func parseHex(_ hex: String) -> (CGFloat, CGFloat, CGFloat, CGFloat)? {
        guard !hex.isEmpty,
              hex.count == 3 || hex.count == 4 || hex.count == 6 || hex.count == 8,
              hex.allSatisfy({ $0.isASCII && $0.isHexDigit }),
              let value = UInt64(hex, radix: 16) else {
            return nil
        }

        switch hex.count {
        case 3:
            let r = CGFloat(((value & 0xF00) >> 8) * 17) / 255.0
            let g = CGFloat(((value & 0x0F0) >> 4) * 17) / 255.0
            let b = CGFloat((value & 0x00F) * 17) / 255.0
            return (r, g, b, 1.0)
        case 4:
            let r = CGFloat(((value & 0xF000) >> 12) * 17) / 255.0
            let g = CGFloat(((value & 0x0F00) >> 8) * 17) / 255.0
            let b = CGFloat(((value & 0x00F0) >> 4) * 17) / 255.0
            let a = CGFloat((value & 0x000F) * 17) / 255.0
            return (r, g, b, a)
        case 6:
            let r = CGFloat((value & 0xFF0000) >> 16) / 255.0
            let g = CGFloat((value & 0x00FF00) >> 8) / 255.0
            let b = CGFloat(value & 0x0000FF) / 255.0
            return (r, g, b, 1.0)
        case 8:
            let r = CGFloat((value & 0xFF000000) >> 24) / 255.0
            let g = CGFloat((value & 0x00FF0000) >> 16) / 255.0
            let b = CGFloat((value & 0x0000FF00) >> 8) / 255.0
            let a = CGFloat(value & 0x000000FF) / 255.0
            return (r, g, b, a)
        default:
            return nil
        }
    }

    static func parseRGBFunction(_ value: String) -> (CGFloat, CGFloat, CGFloat, CGFloat)? {
        guard let (tokens, slashAlphaPart) = splitColorFunctionArguments(value, prefixes: ["rgb(", "rgba("]) else {
            return nil
        }

        guard let r = parseChannel(tokens[0]),
              let g = parseChannel(tokens[1]),
              let b = parseChannel(tokens[2]) else {
            return nil
        }

        let alphaToken = slashAlphaPart ?? (tokens.count == 4 ? tokens[3] : nil)
        let a: CGFloat
        if let alphaToken {
            guard let parsedAlpha = parseAlpha(alphaToken) else { return nil }
            a = parsedAlpha
        } else {
            a = 1.0
        }

        return (r, g, b, a)
    }

    static func parseHSLFunction(_ value: String) -> (CGFloat, CGFloat, CGFloat, CGFloat)? {
        guard let (tokens, slashAlphaPart) = splitColorFunctionArguments(value, prefixes: ["hsl(", "hsla("]) else {
            return nil
        }

        guard let hueDegrees = parseHueDegrees(tokens[0]),
              let saturation = parseHSLPercentOrNumber(tokens[1]),
              let lightness = parseHSLPercentOrNumber(tokens[2]) else {
            return nil
        }

        let alphaToken = slashAlphaPart ?? (tokens.count == 4 ? tokens[3] : nil)
        let a: CGFloat
        if let alphaToken {
            guard let parsedAlpha = parseAlpha(alphaToken) else { return nil }
            a = parsedAlpha
        } else {
            a = 1.0
        }

        let rgba = hslToRGBA(
            hueDegrees: hueDegrees,
            saturation: saturation,
            lightness: lightness,
            alpha: Double(a)
        )
        return (
            CGFloat(rgba.r),
            CGFloat(rgba.g),
            CGFloat(rgba.b),
            CGFloat(rgba.a)
        )
    }

    /// Converts CSS HSL components (`hueDegrees` in degrees, `saturation` and `lightness` in `0...1`,
    /// `alpha` in `0...1`) into clamped sRGB RGBA components in `0...1`.
    static func hslToRGBA(
        hueDegrees: Double,
        saturation: Double,
        lightness: Double,
        alpha: Double
    ) -> (r: Double, g: Double, b: Double, a: Double) {
        var h = hueDegrees.truncatingRemainder(dividingBy: 360.0)
        if h < 0 {
            h += 360.0
        }
        let s = min(max(saturation.isFinite ? saturation : 0.0, 0.0), 1.0)
        let l = min(max(lightness.isFinite ? lightness : 0.0, 0.0), 1.0)
        let a = min(max(alpha.isFinite ? alpha : 0.0, 0.0), 1.0)

        let c = (1.0 - abs(2.0 * l - 1.0)) * s
        let x = c * (1.0 - abs((h / 60.0).truncatingRemainder(dividingBy: 2.0) - 1.0))
        let m = l - c / 2.0

        let (r1, g1, b1): (Double, Double, Double)
        switch h {
        case 0..<60:
            (r1, g1, b1) = (c, x, 0)
        case 60..<120:
            (r1, g1, b1) = (x, c, 0)
        case 120..<180:
            (r1, g1, b1) = (0, c, x)
        case 180..<240:
            (r1, g1, b1) = (0, x, c)
        case 240..<300:
            (r1, g1, b1) = (x, 0, c)
        default:
            (r1, g1, b1) = (c, 0, x)
        }

        return (
            Double(clampDoubleToUnit(r1 + m)),
            Double(clampDoubleToUnit(g1 + m)),
            Double(clampDoubleToUnit(b1 + m)),
            a
        )
    }

    private static func splitColorFunctionArguments(
        _ value: String,
        prefixes: [String]
    ) -> (tokens: [String], slashAlpha: String?)? {
        let lower = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard lower.hasSuffix(")"),
              prefixes.contains(where: { lower.hasPrefix($0) }),
              let openParen = lower.firstIndex(of: "("),
              openParen < lower.index(before: lower.endIndex) else {
            return nil
        }

        let inner = String(lower[lower.index(after: openParen)..<lower.index(before: lower.endIndex)])
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let colorPart: String
        let slashAlphaPart: String?
        if let slashIndex = inner.firstIndex(of: "/") {
            let afterSlash = String(inner[inner.index(after: slashIndex)...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !afterSlash.isEmpty, !afterSlash.contains("/") else { return nil }
            colorPart = String(inner[..<slashIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
            slashAlphaPart = afterSlash
        } else {
            colorPart = inner
            slashAlphaPart = nil
        }

        let tokens: [String]
        if colorPart.contains(",") {
            guard slashAlphaPart == nil else { return nil }
            tokens = colorPart
                .split(separator: ",", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        } else {
            let rawTokens = colorPart.split(whereSeparator: \.isWhitespace).map(String.init)
            var merged: [String] = []
            for token in rawTokens {
                if token == "%", let last = merged.popLast() {
                    merged.append(last + "%")
                } else {
                    merged.append(token)
                }
            }
            tokens = merged
        }

        guard tokens.count == 3 || (tokens.count == 4 && slashAlphaPart == nil) else {
            return nil
        }
        return (tokens, slashAlphaPart)
    }

    private static func parseHueDegrees(_ token: String) -> Double? {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasSuffix("deg") {
            let num = String(trimmed.dropLast(3)).trimmingCharacters(in: .whitespacesAndNewlines)
            return FyreNumberParsing.parseDouble(num)
        }
        if trimmed.hasSuffix("grad") {
            let num = String(trimmed.dropLast(4)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let parsed = FyreNumberParsing.parseDouble(num) else { return nil }
            let deg = parsed * 0.9
            return deg.isFinite ? deg : nil
        }
        if trimmed.hasSuffix("rad") {
            let num = String(trimmed.dropLast(3)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let parsed = FyreNumberParsing.parseDouble(num) else { return nil }
            let deg = parsed * (180.0 / Double.pi)
            return deg.isFinite ? deg : nil
        }
        if trimmed.hasSuffix("turn") {
            let num = String(trimmed.dropLast(4)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let parsed = FyreNumberParsing.parseDouble(num) else { return nil }
            let deg = parsed * 360.0
            return deg.isFinite ? deg : nil
        }
        return FyreNumberParsing.parseDouble(trimmed)
    }

    private static func parseHSLPercentOrNumber(_ token: String) -> Double? {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasSuffix("%") {
            let numberPart = String(trimmed.dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let pct = FyreNumberParsing.parseDouble(numberPart) else { return nil }
            return min(max(pct / 100.0, 0.0), 1.0)
        }
        guard let num = FyreNumberParsing.parseDouble(trimmed) else { return nil }
        return min(max(num / 100.0, 0.0), 1.0)
    }

    private static func parseChannel(_ token: String) -> CGFloat? {
        if token.hasSuffix("%") {
            let numberPart = String(token.dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let pct = FyreNumberParsing.parseDouble(numberPart) else { return nil }
            return clampDoubleToUnit(pct / 100.0)
        }
        guard let num = FyreNumberParsing.parseDouble(token) else { return nil }
        return clampDoubleToUnit(num / 255.0)
    }

    private static func parseAlpha(_ token: String) -> CGFloat? {
        if token.hasSuffix("%") {
            let numberPart = String(token.dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let pct = FyreNumberParsing.parseDouble(numberPart) else { return nil }
            return clampDoubleToUnit(pct / 100.0)
        }
        guard let num = FyreNumberParsing.parseDouble(token) else { return nil }
        return clampDoubleToUnit(num)
    }

    private static func clampDoubleToUnit(_ value: Double) -> CGFloat {
        guard value.isFinite else { return 0.0 }
        return CGFloat(min(max(value, 0.0), 1.0))
    }

    private static func clamp(_ value: CGFloat) -> CGFloat {
        guard value.isFinite else { return 0.0 }
        return min(max(value, 0.0), 1.0)
    }

    private static let namedColors: [String: (CGFloat, CGFloat, CGFloat, CGFloat)] = [
        "transparent": (0, 0, 0, 0),
        "clear": (0, 0, 0, 0),
        "black": (0, 0, 0, 1),
        "white": (1, 1, 1, 1),
        "red": (1, 0, 0, 1),
        "green": (0, 128.0 / 255.0, 0, 1),
        "lime": (0, 1, 0, 1),
        "blue": (0, 0, 1, 1),
        "yellow": (1, 1, 0, 1),
        "orange": (1, 165.0 / 255.0, 0, 1),
        "purple": (128.0 / 255.0, 0, 128.0 / 255.0, 1),
        "pink": (1, 192.0 / 255.0, 203.0 / 255.0, 1),
        "gray": (128.0 / 255.0, 128.0 / 255.0, 128.0 / 255.0, 1),
        "grey": (128.0 / 255.0, 128.0 / 255.0, 128.0 / 255.0, 1),
        "silver": (192.0 / 255.0, 192.0 / 255.0, 192.0 / 255.0, 1),
        "cyan": (0, 1, 1, 1),
        "aqua": (0, 1, 1, 1),
        "magenta": (1, 0, 1, 1),
        "fuchsia": (1, 0, 1, 1),
        "brown": (165.0 / 255.0, 42.0 / 255.0, 42.0 / 255.0, 1),
        "indigo": (75.0 / 255.0, 0, 130.0 / 255.0, 1),
        "mint": (0, 199.0 / 255.0, 190.0 / 255.0, 1),
        "teal": (0, 128.0 / 255.0, 128.0 / 255.0, 1),
        "maroon": (128.0 / 255.0, 0, 0, 1),
        "navy": (0, 0, 128.0 / 255.0, 1),
        "olive": (128.0 / 255.0, 128.0 / 255.0, 0, 1),
    ]
}
