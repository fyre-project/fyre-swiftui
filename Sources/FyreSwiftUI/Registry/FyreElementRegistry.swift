import Foundation
import os
import SwiftUI
import FyreBridge

/// What the engine has to know about an element of the app.
///
/// A form control is registered with ``FyreElementRegistry/registerFormControl(_:_:valueAlias:onlyWithValue:role:defaultValue:valueIsSecret:defaultMin:defaultMax:stateAttributes:sendsEachMember:reportsTextSelection:observedAttributes:templateSlots:jsProperties:jsMethods:dispatchedEvents:_:)``,
/// which needs no descriptor. An element that only has a state, such as one that the user can open, says here in which attributes it is.
public struct FyreElementDescriptor: Sendable, Equatable, Hashable {
    /// What an element that is no form control can be in a `<WebForm>`.
    public enum FormRole: Sendable, Equatable, Hashable {
        case none
        /// The form itself.
        case form
        /// With `type="submit"` or `type="reset"`, it sends or resets its form.
        case button
    }

    public let observedAttributes: [String]
    /// What the element is in a `<WebForm>`. A form checks the value of a `.control`, and sends it under its `name`.
    public var formRole: FyreFormRole {
        if control != nil { return .control }
        return switch ownFormRole {
        case .none: .none
        case .form: .form
        case .button: .button
        }
    }
    public let controlStateSchema: FyreControlStateSchema
    /// The attributes that hold the value of an element that is no form control, such as `isExpanded`. The first one that the
    /// element has counts.
    public let valueAttributes: [String]
    /// Those of them that also mean true with their own name, as in `open="open"`. In a state that is true or false, each
    /// attribute means true without a value.
    public let presenceAttributes: [String]
    /// The value of an element that has none of them, as the first one would write it. So a `<Section>` without
    /// `isExpanded` is open. Without this, the value is empty or false, and a number is the lowest one of its range, or 0.
    public let defaultValue: String?
    /// Whether the value is a password. No style, log or saved file sees it then.
    public let valueIsSecret: Bool
    /// The attributes that say something about the element, such as `axis="vertical"`. `disabled` and `aria-disabled` mean
    /// the same for every element without this, and so do `required`, `readonly` and `multiple` for every control.
    public let stateAttributes: [FyreStateAttribute]
    /// The attributes that hold the address of a link. The first one that is not blank counts.
    public let linkAttributes: [String]
    /// How the page of a link comes. With `.push`, the element is a link without an address, too. Then only a script of the page knows
    /// where it leads.
    public let linkOpens: FyreLinkOpens
    public let defaultAriaRole: String
    public let templateSlots: [String]
    public let jsProperties: [String]
    public let jsMethods: [String]
    public let dispatchedEvents: [String]

    private var ownFormRole: FormRole
    /// What only a form control has. Only ``FyreElementRegistry/registerFormControl`` gives it.
    private(set) var control: FyreControlTraits?

    public init(
        observedAttributes: [String] = [],
        formRole: FormRole = .none,
        controlStateSchema: FyreControlStateSchema = .none,
        valueAttributes: [String] = [],
        presenceAttributes: [String] = [],
        defaultValue: String? = nil,
        valueIsSecret: Bool = false,
        stateAttributes: [FyreStateAttribute] = [],
        linkAttributes: [String] = [],
        linkOpens: FyreLinkOpens = .inPlace,
        defaultAriaRole: String = "",
        templateSlots: [String] = [],
        jsProperties: [String] = [],
        jsMethods: [String] = [],
        dispatchedEvents: [String] = []
    ) {
        self.observedAttributes = observedAttributes
        ownFormRole = formRole
        self.controlStateSchema = controlStateSchema
        self.valueAttributes = valueAttributes
        self.presenceAttributes = presenceAttributes
        self.defaultValue = defaultValue
        self.valueIsSecret = valueIsSecret
        self.stateAttributes = stateAttributes
        self.linkAttributes = linkAttributes
        self.linkOpens = linkOpens
        self.defaultAriaRole = defaultAriaRole
        self.templateSlots = templateSlots
        self.jsProperties = jsProperties
        self.jsMethods = jsMethods
        self.dispatchedEvents = dispatchedEvents
    }

    /// Whether the element has this attribute, on this system.
    func reads(_ attribute: String) -> Bool {
        observedAttributes.contains(attribute)
            || [control?.selectionStartAttribute, control?.selectionEndAttribute].contains(attribute)
    }

    /// The descriptor of an element as the manifest has it.
    init(definition: FyreElementDefinitionSpec) {
        self.init(
            observedAttributes: definition.observedAttributes,
            formRole: definition.formRole == .form ? .form : definition.formRole == .button ? .button : .none,
            controlStateSchema: definition.controlStateSchema,
            valueAttributes: definition.valueAttributes,
            presenceAttributes: definition.presenceAttributes,
            defaultValue: definition.defaultValue,
            valueIsSecret: definition.valueIsSecret,
            stateAttributes: definition.stateAttributes,
            linkAttributes: definition.linkAttributes,
            linkOpens: definition.linkOpens,
            defaultAriaRole: definition.defaultAriaRole,
            templateSlots: definition.templateSlots,
            jsProperties: definition.jsProperties,
            jsMethods: definition.jsMethods,
            dispatchedEvents: definition.dispatchedEvents
        )
        guard definition.formRole == .control else { return }
        control = FyreControlTraits(
            valueAlias: definition.valueAlias,
            formRoleAttributes: definition.formRoleAttributes,
            sendsEachMember: definition.sendsEachMember,
            minAttributes: definition.minAttributes,
            maxAttributes: definition.maxAttributes,
            stepAttributes: definition.stepAttributes,
            defaultMin: definition.defaultMin,
            defaultMax: definition.defaultMax,
            selectionStartAttribute: definition.selectionStartAttribute,
            selectionEndAttribute: definition.selectionEndAttribute
        )
    }

    /// The descriptor of a form control.
    init(
        control: FyreControlTraits,
        observedAttributes: [String],
        controlStateSchema: FyreControlStateSchema,
        defaultValue: String?,
        valueIsSecret: Bool,
        stateAttributes: [FyreStateAttribute],
        defaultAriaRole: String,
        templateSlots: [String],
        jsProperties: [String],
        jsMethods: [String],
        dispatchedEvents: [String]
    ) {
        self.init(
            observedAttributes: observedAttributes,
            controlStateSchema: controlStateSchema,
            defaultValue: defaultValue,
            valueIsSecret: valueIsSecret,
            stateAttributes: stateAttributes,
            defaultAriaRole: defaultAriaRole,
            templateSlots: templateSlots,
            jsProperties: jsProperties,
            jsMethods: jsMethods,
            dispatchedEvents: dispatchedEvents
        )
        self.control = control
    }

    /// The element of the manifest.
    func definition(of tagName: String, contextSpecificModifiers: Bool, dispatchedEvents: [String]) -> FyreElementDefinitionSpec {
        FyreElementDefinitionSpec(
            tagName: tagName,
            observedAttributes: observedAttributes,
            formRole: formRole,
            formRoleAttributes: control?.formRoleAttributes ?? [],
            controlStateSchema: controlStateSchema,
            valueAlias: control?.valueAlias ?? "",
            valueAttributes: valueAttributes,
            presenceAttributes: presenceAttributes,
            defaultValue: defaultValue,
            valueIsSecret: valueIsSecret,
            sendsEachMember: control?.sendsEachMember ?? false,
            minAttributes: control?.minAttributes ?? [],
            maxAttributes: control?.maxAttributes ?? [],
            stepAttributes: control?.stepAttributes ?? [],
            defaultMin: control?.defaultMin,
            defaultMax: control?.defaultMax,
            stateAttributes: stateAttributes,
            linkAttributes: linkAttributes,
            linkOpens: linkOpens,
            selectionStartAttribute: control?.selectionStartAttribute ?? "",
            selectionEndAttribute: control?.selectionEndAttribute ?? "",
            defaultAriaRole: defaultAriaRole,
            templateSlots: templateSlots,
            contextSpecificModifiers: contextSpecificModifiers,
            jsProperties: jsProperties,
            jsMethods: jsMethods,
            dispatchedEvents: dispatchedEvents
        )
    }
}

/// What the manifest says about a form control, and about no other element.
struct FyreControlTraits: Sendable, Equatable, Hashable {
    /// The attribute that `value` is an alias of, or an empty string if it is `value` itself.
    var valueAlias = ""
    /// The element is only a control with one of these attributes. If this is empty, it always is one.
    var formRoleAttributes: [String] = []
    var sendsEachMember = false
    var minAttributes: [String] = []
    var maxAttributes: [String] = []
    var stepAttributes: [String] = []
    var defaultMin: String?
    var defaultMax: String?
    var selectionStartAttribute = ""
    var selectionEndAttribute = ""
}

/// The elements, modifiers, functions and capabilities that a page can use.
///
/// ``standard()`` has those of SwiftUI. Add those of your app before ``FyreEngine/start()``. Later calls change nothing and report
/// `FYRE-REG-001`. Only capabilities can come and go at any time.
@MainActor
public final class FyreElementRegistry {
    private static let logger = Logger(subsystem: "FyreSwiftUI", category: "Registry")

    /// The 9 exact lowercase VML reserved document envelope tags (`vml`, `head`, `body`,
    /// `title`, `meta`, `link`, `script`, `style`, `template`) that dialect registries MUST NOT
    /// shadow (`client-spec`). PascalCase component tags such as `<Link>` and `<Title>`
    /// remain completely valid and distinct.
    static let reservedEnvelopeTags: Set<String> = [
        "vml", "head", "body", "title", "meta", "link", "script", "style", "template",
    ]

    typealias ViewModifierFactory = @MainActor (ModifierCall) throws -> AnyRuntimeViewModifier
    typealias TextModifierFactory = @MainActor (ModifierCall) throws -> AnyRuntimeTextModifier
    typealias ImageModifierFactory = @MainActor (ModifierCall) throws -> AnyRuntimeImageModifier
    typealias ShapeModifierFactory = @MainActor (ModifierCall) throws -> AnyRuntimeShapeModifier
    private typealias OffMainSyntaxValidator = @Sendable (ModifierCall) -> Bool

    /// Result of attempting to render a registered view for a ``FyreNode``.
    enum ViewRenderResult {
        /// A registered view builder succeeded and produced a view.
        case rendered(AnyView)
        /// A registered view builder threw an error and degraded to a children fallback.
        case failedFallback(AnyView)
        /// No view builder is registered for the node's exact case-sensitive tag name.
        case unknown
    }

    private struct RegisteredFactory<Factory> {
        /// The type of a built-in modifier.
        let typeID: ObjectIdentifier?
        let factory: Factory
    }

    private var viewBuilders: [String: @MainActor (FyreNode, FyreElementSurroundings) throws -> AnyView] = [:]
    private var lowercasedViewTags: [String: String] = [:]
    private var contextSpecificModifierTags: Set<String> = []
    /// The elements whose views are a part of ``NodeContent``.
    private var plainViewTags: Set<String> = []
    /// The elements that are always exactly one view.
    private var oneViewTags: Set<String> = []
    /// Those of them that can have a style for the list around them.
    private var rowStyleTags: Set<String> = []
    private var elementDescriptors: [String: FyreElementDescriptor] = [:] {
        didSet { knownSecrets = nil }
    }
    private var knownSecrets: FyreSecrets?
    /// The attributes of SwiftUI's elements that not every system has, or only its newer versions. An element registers those that this system
    /// has, and the author of a page reads that it does not have the others.
    static let attributesOfSomeSystems = [
        "PhotosPicker": ["selectionRange:min", "selectionRange:max"], "Tab": ["badge", "disabled"], "TextField": ["selectionStart", "selectionEnd"],
    ]
    /// Those that this system does not have, for each element that it has.
    var missingAttributes: [String: [String]] = [:]
    private var viewModifiers: [String: [RegisteredFactory<ViewModifierFactory>]] = [:]
    private var textModifiers: [String: [RegisteredFactory<TextModifierFactory>]] = [:]
    private var imageModifiers: [String: [RegisteredFactory<ImageModifierFactory>]] = [:]
    private var shapeModifiers: [String: [RegisteredFactory<ShapeModifierFactory>]] = [:]
    private var attributeReferences: Set<String> = []
    private var inheritedModifiers: Set<ObjectIdentifier> = []
    private var syntaxValidators: [String: [RegisteredFactory<OffMainSyntaxValidator>]] = [:]
    /// The elements that are no views, and their modifiers, for each type that they have.
    private var contentKinds: [ObjectIdentifier: any AnyFyreContentKind] = [:]
    private var nativeFunctions: [String: @MainActor (FyrePageCall) async throws -> (any Encodable)?] = [:]
    private var capabilities: [String: any FyreCapabilityProvider] = [:]
    /// The engines to tell about capabilities that come or go.
    private let engines = NSHashTable<FyreEngine>.weakObjects()
    /// How many starts of an engine are running or have succeeded.
    private var startCount = 0

    /// Monotonically incremented whenever any modifier is registered on this registry.
    private(set) var modifierGeneration: UInt64 = 0

    public init() {}

    // MARK: - Engine Start

    /// From now on, only capabilities can change.
    func freeze(for engine: FyreEngine) {
        engines.add(engine)
        startCount += 1
    }

    /// Takes back ``freeze(for:)`` when the start has failed.
    func unfreeze() {
        startCount -= 1
    }

    /// Once an engine has started, reports an error and returns `false`.
    private func canRegister(_ item: String) -> Bool {
        guard startCount > 0 else { return true }
        FyreDiagnostics.emit(
            code: .reg001,
            message: "Did not register the \(item), because an engine has already started with this registry.",
            hint: "Register it before FyreEngine.start(). The first openTab(url:) also starts the engine."
        )
        return false
    }

    // MARK: - View Registration & Lookup

    /// Registers a view of the app for an exact case-sensitive tag name.
    ///
    /// ```swift
    /// registry.registerView("SalesChart") { node in SalesChart(node: node) }
    /// ```
    ///
    /// The view reads its element, and tells the page what the user wants through ``FyreRenderContext``. If `make` throws an error, the
    /// children of the element take its place, and the rest of the page stays as it is. Return a view of one type, and not an `AnyView`:
    /// that can hold any number of views, so a `<List>` has to build every row with such an element at once to count its rows.
    ///
    /// An element in which people change a value is a form control. Register it with
    /// ``registerFormControl(_:_:valueAlias:onlyWithValue:role:defaultValue:valueIsSecret:defaultMin:defaultMax:stateAttributes:sendsEachMember:reportsTextSelection:observedAttributes:templateSlots:jsProperties:jsMethods:dispatchedEvents:_:)``
    /// instead. For all other elements, `descriptor` says what the engine has to know, such as the attributes that a script reads.
    ///
    /// The names of the document itself, such as `body` and `link`, and those that no page can write are refused with `FYRE-TAG-004`.
    public func registerView<V: View>(
        _ tagName: String,
        descriptor: FyreElementDescriptor? = nil,
        _ make: @escaping @MainActor (FyreNode) throws -> V
    ) {
        registerView(tagName, contextSpecificModifiers: false, descriptor: descriptor, make)
    }

    /// `contextSpecificModifiers` says that the view applies the modifiers for a text, an image or a shape itself.
    func registerView<V: View>(
        _ tagName: String,
        contextSpecificModifiers: Bool,
        descriptor: FyreElementDescriptor? = nil,
        _ make: @escaping @MainActor (FyreNode) throws -> V
    ) {
        register(V.self, as: tagName, contextSpecificModifiers: contextSpecificModifiers, descriptor: descriptor) { node, _ in
            AnyView(try make(node))
        }
    }

    /// For a view with a `@State` or an `@Environment` of its own that needs what stands around its element when it is made.
    func registerSurroundedView<V: View>(
        _ tagName: String,
        descriptor: FyreElementDescriptor? = nil,
        _ make: @escaping @MainActor (FyreNode, FyreElementSurroundings) throws -> V
    ) {
        register(V.self, as: tagName, contextSpecificModifiers: false, descriptor: descriptor) { AnyView(try make($0, $1)) }
    }

    /// Registers a view without a `@State` or an `@Environment` of its own.
    ///
    /// Its `body` becomes a part of the one of ``NodeContent``. So SwiftUI does not follow the element once more for it.
    func registerPlainView<V: View>(
        _ tagName: String,
        contextSpecificModifiers: Bool = false,
        descriptor: FyreElementDescriptor? = nil,
        _ make: @escaping @MainActor (FyreNode, FyreElementSurroundings) -> V
    ) {
        register(V.self, as: tagName, isPlain: true, contextSpecificModifiers: contextSpecificModifiers, descriptor: descriptor) {
            AnyView(make($0, $1).body)
        }
    }

    func register<V: View>(
        _ type: V.Type,
        as tagName: String,
        isPlain: Bool = false,
        contextSpecificModifiers: Bool,
        descriptor: FyreElementDescriptor?,
        _ make: @escaping @MainActor (FyreNode, FyreElementSurroundings) throws -> AnyView
    ) {
        guard canRegister(element: tagName) else { return }
        viewBuilders[tagName] = make
        // The element of an app can have any attribute.
        missingAttributes[tagName] = nil
        if isPlain { plainViewTags.insert(tagName) } else { plainViewTags.remove(tagName) }
        oneViewTags.remove(tagName)
        rowStyleTags.remove(tagName)
        lowercasedViewTags[tagName.lowercased()] = tagName
        if contextSpecificModifiers {
            contextSpecificModifierTags.insert(tagName)
        } else {
            contextSpecificModifierTags.remove(tagName)
        }
        if let descriptor {
            elementDescriptors[tagName] = descriptor
        } else {
            elementDescriptors.removeValue(forKey: tagName)
        }
        guard V.isOneView else { return }
        oneViewTags.insert(tagName)
        if V.hasRowStyle { rowStyleTags.insert(tagName) }
    }

    /// Whether a page can write this name, and no engine has started yet.
    private func canRegister(element tagName: String) -> Bool {
        if Self.reservedEnvelopeTags.contains(tagName) {
            FyreDiagnostics.emit(
                code: .tag004,
                message: "Rejected registration of reserved lowercase VML envelope tag '<\(tagName)>'.",
                hint: "Use a PascalCase component tag name (such as '<Link>' or '<Title>') instead of shadowing reserved lowercase VML envelope tags."
            )
            return false
        }
        // The engine refuses to start with such a name.
        guard tagName.wholeMatch(of: /[A-Za-z_:][A-Za-z0-9_:.-]*/) != nil else {
            FyreDiagnostics.emit(
                code: .tag004,
                message: "Did not register the element '<\(tagName)>', because no page can write this name.",
                hint: "Begin with a letter, and use only letters, digits, '-', '_', '.' and ':', as in 'Map3D'."
            )
            return false
        }
        return canRegister("element '<\(tagName)>'")
    }

    /// Whether the element `tagName` is always exactly one view. A list builds its rows only near the screen if so.
    func isOneView(_ tagName: String) -> Bool {
        oneViewTags.contains(tagName)
    }

    /// Whether the Swift code of the element `tagName`, which is one view, can have a style such as `listRowBackground`.
    func hasRowStyle(_ tagName: String) -> Bool {
        rowStyleTags.contains(tagName)
    }

    /// Returns the ``FyreElementDescriptor`` metadata registered for `tagName`, if any.
    func elementDescriptor(for tagName: String) -> FyreElementDescriptor? {
        elementDescriptors[tagName]
    }

    /// Whether the element is something that people use, and so can have the focus. A list is only if they can select its rows.
    func isControlOrLink(_ node: FyreNode) -> Bool {
        guard isControlOrLink(node.tagName) else { return false }
        let attributes = elementDescriptors[node.tagName]?.control?.formRoleAttributes ?? []
        return attributes.isEmpty || attributes.contains { node.attributes[$0] != nil }
    }

    private func isControlOrLink(_ tagName: String) -> Bool {
        guard let descriptor = elementDescriptors[tagName] else { return false }
        return [.control, .button].contains(descriptor.formRole)
            || ["button", "link"].contains(descriptor.defaultAriaRole) || tagName == "Menu"
    }

    /// Renders a registered view for `node` using exact case-sensitive tag lookup
    /// inside a central error boundary, distinguishing successful renders from
    /// thrown-builder fallbacks and unregistered tags.
    func renderViewResult(
        for node: FyreNode,
        in surroundings: FyreElementSurroundings = FyreElementSurroundings(),
        onError: (@MainActor (any Error) -> Void)? = nil
    ) -> ViewRenderResult {
        if node.tagName == "body" { return .rendered(AnyView(PageBody(node: node))) }
        guard let builder = viewBuilders[node.tagName] else {
            return .unknown
        }
        do {
            return .rendered(try builder(node, surroundings))
        } catch {
            onError?(error)
            return .failedFallback(
                AnyView(
                    SwiftUI.Group {
                        node.childrenViews()
                    }
                )
            )
        }
    }

    /// Renders a registered view for `node` using exact case-sensitive tag lookup
    /// inside a central error boundary.
    ///
    /// - Returns: `nil` when `node.tagName` is not registered. When a registered
    ///   builder throws, logs the failure, invokes `onError`, and falls back to
    ///   rendering `node.childrenViews()` with `.disabled(node.isDisabled)` and
    ///   `.environment(node)` so sibling views remain interactive.
    func renderView(
        for node: FyreNode,
        onError: (@MainActor (any Error) -> Void)? = nil
    ) -> AnyView? {
        if plainViewTags.contains(node.tagName) { return AnyView(PlainElement(node: node, registry: self)) }
        switch renderViewResult(for: node, onError: onError) {
        case .rendered(let view):
            return view
        case .failedFallback(let fallbackView):
            return AnyView(
                fallbackView
                    .disabled(node.isDisabled)
                    .environment(node)
            )
        case .unknown:
            return nil
        }
    }

    /// Returns `true` if a view is registered for the exact case-sensitive `tagName`.
    func hasView(for tagName: String) -> Bool {
        viewBuilders[tagName] != nil
    }

    /// Returns a registered tag name matching `tagName` case-insensitively in O(1), if one exists
    /// with different casing (never suggests an exact-case already-registered tag).
    func suggestedViewTag(for tagName: String) -> String? {
        guard viewBuilders[tagName] == nil,
              let candidate = lowercasedViewTags[tagName.lowercased()],
              candidate != tagName
        else {
            return nil
        }
        return candidate
    }

    /// Returns `true` if any modifier (view, text, image, or shape) is registered under `name`.
    func hasAnyModifier(named name: String) -> Bool {
        viewModifiers[name] != nil
            || textModifiers[name] != nil
            || imageModifiers[name] != nil
            || shapeModifiers[name] != nil
    }

    /// Whether the element is a `<Text>` with the view of the client, and not with one of the app.
    func isBuiltInText(_ tagName: String) -> Bool { tagName == "Text" && plainViewTags.contains(tagName) }

    /// Whether the element is an `<Image>` with the view of the client, and not with one of the app.
    func isBuiltInImage(_ tagName: String) -> Bool { tagName == "Image" && plainViewTags.contains(tagName) }

    /// Returns `true` if the view for `tagName` applies its own context-specific
    /// modifiers (such as `Text`, `Image`, or `Shape` views).
    func isContextSpecificModifierView(_ tagName: String) -> Bool {
        contextSpecificModifierTags.contains(tagName)
    }

    // MARK: - Content That Is No View

    /// Registers an element of the app that is no view but a part of one, such as a mark in a chart or a pin on a map.
    ///
    /// ```swift
    /// registry.registerContent("BarMark") { node, page in
    ///     AnyChartContent(BarMark(x: .value("x", node.attributeValue(for: "x") ?? ""), y: .value("y", node.finiteDouble(for: "y") ?? 0)))
    /// }
    /// ```
    ///
    /// `make` returns the type that all such parts have in common, here `AnyChartContent` of Swift Charts. The view around them asks for the same type
    /// with ``FyreRenderContext/content(of:in:as:)``. Anywhere else on a page, the element shows nothing. If `make` throws an error, only this
    /// element is missing.
    ///
    /// The element has the modifiers that ``registerContentModifier(_:_:)`` has registered for this type, and no others. The same name can also be the one of a view,
    /// or of another type of content.
    public func registerContent<Content>(
        _ tagName: String, _ make: @escaping @MainActor (_ node: FyreNode, _ page: FyreRenderContext) throws -> Content
    ) {
        guard canRegister(element: tagName) else { return }
        newContentKind(Content.self).elements[tagName] = make
        if lowercasedViewTags[tagName.lowercased()] == nil { lowercasedViewTags[tagName.lowercased()] = tagName }
    }

    /// Registers a modifier for the elements of ``registerContent(_:_:)`` that have the same type.
    ///
    /// ```swift
    /// registry.registerContentModifier("opacity") { arguments in
    ///     let opacity: Double = try arguments.value(at: 0)
    ///     return { (mark: AnyChartContent) in AnyChartContent(mark.opacity(opacity)) }
    /// }
    /// ```
    ///
    /// ``FyreArguments`` says what happens to arguments that are missing or wrong.
    public func registerContentModifier<Content>(
        _ name: String, _ make: @escaping @MainActor (FyreArguments) throws -> @MainActor (Content) -> Content
    ) {
        guard canRegister("modifier '\(name)'") else { return }
        newContentKind(Content.self).modifiers[name, default: []].append(make)
        syntaxValidators[name, default: []].append(RegisteredFactory(typeID: nil) { @Sendable _ in true })
        modifierGeneration &+= 1
    }

    /// The elements and modifiers for content of this type, if there are any.
    func contentKind<Content>(_ type: Content.Type) -> FyreContentKind<Content>? {
        contentKinds[ObjectIdentifier(type)] as? FyreContentKind<Content>
    }

    private func newContentKind<Content>(_ type: Content.Type) -> FyreContentKind<Content> {
        if let kind = contentKind(type) { return kind }
        let kind = FyreContentKind<Content>()
        contentKinds[ObjectIdentifier(type)] = kind
        return kind
    }

    /// Whether `tagName` is an element that is only a part of a view.
    func isContent(_ tagName: String) -> Bool {
        viewBuilders[tagName] == nil && contentKinds.values.contains { $0.elementNames.contains(tagName) }
    }

    /// The elements with a modifier of this name that are no views.
    func contentElements(withModifier name: String) -> [String] {
        contentKinds.values.filter { $0.modifierNames.contains(name) }.flatMap(\.elementNames).sorted()
    }

    // MARK: - Modifiers of the App

    /// Registers a modifier of the app, which the styles of a page then use like one of SwiftUI.
    ///
    /// ```swift
    /// registry.registerViewModifier("card") { arguments in
    ///     Card(
    ///         title: try arguments.value(at: 0),
    ///         tint: try arguments.valueIfPresent("tint") ?? .blue,
    ///         tone: try arguments.valueIfPresent("tone") ?? .calm // enum Tone: String { case calm, loud }
    ///     )
    /// }
    /// ```
    ///
    /// The page writes `card("New", tint: .red)`. ``FyreArguments`` says what happens to arguments that are missing or wrong. `Card` is a
    /// `ViewModifier` like any other, and finds its element with `@Environment(FyreNode.self)`. In a stylesheet, `@supports (card())`
    /// is true, whatever the arguments are.
    ///
    /// If there already is a modifier with this name, the new one comes first, and the other one gets the arguments that it refuses.
    ///
    /// - Parameters:
    ///   - isInherited: Whether the modifier only changes the environment, such as `chartLegend(.hidden)`. A view that the page opens in a stack then
    ///     gets it from around the stack, as in SwiftUI.
    ///   - attributeLabels: The labels whose `attr(…)` stays an attribute, such as `value` for `chartXSelection(value: attr(day))`. The modifier reads a
    ///     ``FyreAttribute`` there, so it can tell the page what the user has chosen. Everywhere else, it gets what the attribute holds.
    public func registerViewModifier<Modifier: ViewModifier>(
        _ name: String,
        isInherited: Bool = false,
        attributeLabels: [String] = [],
        _ make: @escaping @MainActor (FyreArguments) throws -> Modifier
    ) {
        guard canRegister("modifier '\(name)'") else { return }
        add(name, to: &viewModifiers, Self.factory { AnyRuntimeViewModifier(try make($0)) }) { _ in true }
        if isInherited { inheritedModifiers.insert(ObjectIdentifier(Modifier.self)) }
        noteAttributeReferences(attributeLabels, of: name)
    }

    /// Registers a modifier for `<Text>` alone, which gives back a `Text`. So it also works for a part of a text.
    ///
    /// ```swift
    /// registry.registerTextModifier("loud") { _ in { text in text.bold().foregroundStyle(.red) } }
    /// ```
    public func registerTextModifier(
        _ name: String, _ make: @escaping @MainActor (FyreArguments) throws -> @MainActor (SwiftUI.Text) -> SwiftUI.Text
    ) {
        guard canRegister("modifier '\(name)'") else { return }
        add(name, to: &textModifiers, Self.factory { AnyRuntimeTextModifier(try make($0)) }) { _ in true }
    }

    /// Registers a modifier for `<Image>` alone, which gives back an `Image`.
    public func registerImageModifier(
        _ name: String, _ make: @escaping @MainActor (FyreArguments) throws -> @MainActor (SwiftUI.Image) -> SwiftUI.Image
    ) {
        guard canRegister("modifier '\(name)'") else { return }
        add(name, to: &imageModifiers, Self.factory { AnyRuntimeImageModifier(try make($0)) }) { _ in true }
    }

    /// Registers a modifier for shapes alone. If it gives back a shape, others such as `trim` and `fill` can follow.
    ///
    /// ```swift
    /// registry.registerShapeModifier("half") { _ in { shape in shape.trim(from: 0, to: 0.5) } }
    /// ```
    public func registerShapeModifier(
        _ name: String, _ make: @escaping @MainActor (FyreArguments) throws -> @MainActor (any SwiftUI.Shape) -> any View
    ) {
        guard canRegister("modifier '\(name)'") else { return }
        add(name, to: &shapeModifiers, Self.factory { AnyRuntimeShapeModifier(try make($0)) }) { _ in true }
    }

    private static func factory<Modifier>(
        _ make: @escaping @MainActor (FyreArguments) throws -> Modifier
    ) -> @MainActor (ModifierCall) throws -> Modifier {
        { call in try FyreArguments(call).read(by: make) }
    }

    // MARK: - Built-In Modifiers

    /// Registers a generic ``RuntimeViewModifier`` indexed by its `baseName`.
    func registerViewModifier<M: RuntimeViewModifier>(_ type: M.Type) {
        guard canRegister("modifier '\(M.baseName)'") else { return }
        add(
            M.baseName, of: ObjectIdentifier(type), to: &viewModifiers,
            { AnyRuntimeViewModifier(try M(syntax: $0)) }, isSupported: { (try? M(syntax: $0)) != nil }
        )
        noteAttributeReferences(M.attributeReferences, of: M.baseName)
    }

    /// Notes that these arguments of a modifier take the name of an attribute, not its value. Each is a label, or an index.
    func noteAttributeReferences(_ arguments: [String], of modifier: String) {
        attributeReferences.formUnion(arguments.map { "\(modifier).\($0)" })
    }

    /// Registers a modifier that only changes the environment, such as `font`, or the style of a control. SwiftUI hands both from around a
    /// stack to every view in it.
    func registerInheritedModifier<M: RuntimeViewModifier>(_ type: M.Type) {
        registerViewModifier(type)
        inheritedModifiers.insert(ObjectIdentifier(type))
    }

    /// Whether a view in a stack gets `modifier` from around the stack.
    func isInherited(_ modifier: any ViewModifier) -> Bool {
        inheritedModifiers.contains(ObjectIdentifier(type(of: modifier)))
    }

    /// Whether an argument takes the name of an attribute, not its value. `argument` is its label, or its index.
    func takesAttributeName(_ argument: String, of modifier: String) -> Bool {
        attributeReferences.contains("\(modifier).\(argument)")
    }

    /// Registers a ``RuntimeTextModifier`` indexed by its `baseName`.
    func registerTextModifier<M: RuntimeTextModifier>(_ type: M.Type) {
        guard canRegister("modifier '\(M.baseName)'") else { return }
        add(
            M.baseName, of: ObjectIdentifier(type), to: &textModifiers,
            { AnyRuntimeTextModifier(try M(syntax: $0)) }, isSupported: { (try? M(syntax: $0)) != nil }
        )
    }

    /// Registers a ``RuntimeImageModifier`` indexed by its `baseName`.
    func registerImageModifier<M: RuntimeImageModifier>(_ type: M.Type) {
        guard canRegister("modifier '\(M.baseName)'") else { return }
        add(
            M.baseName, of: ObjectIdentifier(type), to: &imageModifiers,
            { AnyRuntimeImageModifier(try M(syntax: $0)) }, isSupported: { (try? M(syntax: $0)) != nil }
        )
    }

    /// Registers a ``RuntimeShapeModifier`` indexed by its `baseName`.
    func registerShapeModifier<M: RuntimeShapeModifier>(_ type: M.Type) {
        guard canRegister("modifier '\(M.baseName)'") else { return }
        add(
            M.baseName, of: ObjectIdentifier(type), to: &shapeModifiers,
            { AnyRuntimeShapeModifier(try M(syntax: $0)) }, isSupported: { (try? M(syntax: $0)) != nil }
        )
    }

    /// Adds a modifier in front of the others with its name, and takes away the one of the same type.
    ///
    /// The engine asks `isSupported` for `@supports`, on a thread of its own.
    private func add<Factory>(
        _ name: String,
        of typeID: ObjectIdentifier? = nil,
        to factories: inout [String: [RegisteredFactory<Factory>]],
        _ factory: Factory,
        isSupported: @escaping OffMainSyntaxValidator
    ) {
        if let typeID {
            factories[name]?.removeAll { $0.typeID == typeID }
            syntaxValidators[name]?.removeAll { $0.typeID == typeID }
        }
        factories[name, default: []].append(RegisteredFactory(typeID: typeID, factory: factory))
        syntaxValidators[name, default: []].append(RegisteredFactory(typeID: typeID, factory: isSupported))
        modifierGeneration &+= 1
    }

    // MARK: - Modifier Resolution

    /// Resolves a view modifier in O(1) by its `baseName`, preferring later registrations
    /// so custom overrides take precedence over built-ins.
    func resolveViewModifier(
        named name: String,
        syntax: ModifierCall
    ) -> AnyRuntimeViewModifier? {
        resolveViewModifierWithDiagnostic(named: name, syntax: syntax).modifier
    }

    /// Resolves a view modifier in O(1) and returns the highest-precedence parse error when registered factories reject `syntax`.
    func resolveViewModifierWithDiagnostic(
        named name: String,
        syntax: ModifierCall
    ) -> (modifier: AnyRuntimeViewModifier?, lastError: (any Error)?) {
        guard let factories = viewModifiers[name] else { return (nil, nil) }
        var primaryError: (any Error)?
        for entry in factories.reversed() {
            do {
                return (try entry.factory(syntax), nil)
            } catch {
                if primaryError == nil {
                    primaryError = error
                }
            }
        }
        return (nil, primaryError)
    }

    /// Resolves a text modifier in O(1) by its `baseName`.
    func resolveTextModifier(
        named name: String,
        syntax: ModifierCall
    ) -> AnyRuntimeTextModifier? {
        resolveTextModifierWithDiagnostic(named: name, syntax: syntax).modifier
    }

    /// Resolves a text modifier in O(1) and returns the highest-precedence parse error when registered factories reject `syntax`.
    func resolveTextModifierWithDiagnostic(
        named name: String,
        syntax: ModifierCall
    ) -> (modifier: AnyRuntimeTextModifier?, lastError: (any Error)?) {
        guard let factories = textModifiers[name] else { return (nil, nil) }
        var primaryError: (any Error)?
        for entry in factories.reversed() {
            do {
                return (try entry.factory(syntax), nil)
            } catch {
                if primaryError == nil {
                    primaryError = error
                }
            }
        }
        return (nil, primaryError)
    }

    /// Resolves an image modifier in O(1) by its `baseName`.
    func resolveImageModifier(
        named name: String,
        syntax: ModifierCall
    ) -> AnyRuntimeImageModifier? {
        resolveImageModifierWithDiagnostic(named: name, syntax: syntax).modifier
    }

    /// Resolves an image modifier in O(1) and returns the highest-precedence parse error when registered factories reject `syntax`.
    func resolveImageModifierWithDiagnostic(
        named name: String,
        syntax: ModifierCall
    ) -> (modifier: AnyRuntimeImageModifier?, lastError: (any Error)?) {
        guard let factories = imageModifiers[name] else { return (nil, nil) }
        var primaryError: (any Error)?
        for entry in factories.reversed() {
            do {
                return (try entry.factory(syntax), nil)
            } catch {
                if primaryError == nil {
                    primaryError = error
                }
            }
        }
        return (nil, primaryError)
    }

    /// Resolves a shape modifier in O(1) by its `baseName`.
    func resolveShapeModifier(
        named name: String,
        syntax: ModifierCall
    ) -> AnyRuntimeShapeModifier? {
        resolveShapeModifierWithDiagnostic(named: name, syntax: syntax).modifier
    }

    /// Resolves a shape modifier in O(1) and returns the highest-precedence parse error when registered factories reject `syntax`.
    func resolveShapeModifierWithDiagnostic(
        named name: String,
        syntax: ModifierCall
    ) -> (modifier: AnyRuntimeShapeModifier?, lastError: (any Error)?) {
        guard let factories = shapeModifiers[name] else { return (nil, nil) }
        var primaryError: (any Error)?
        for entry in factories.reversed() {
            do {
                return (try entry.factory(syntax), nil)
            } catch {
                if primaryError == nil {
                    primaryError = error
                }
            }
        }
        return (nil, primaryError)
    }

    // MARK: - Native Functions

    /// Registers a function that a page calls with `fyre.call("name", argument)`, or as a method of an element.
    ///
    /// ```swift
    /// registry.registerFunction("deleteDraft") { call in
    ///     let draft = try call.argument(as: Draft.self)
    ///     guard call.hasUserActivation else { throw FyreCallError(.notAllowed, "Tap Delete first.") }
    ///     return try await drafts.delete(draft)
    /// }
    /// ```
    ///
    /// The page gets the result as JSON, or `Data` as an `ArrayBuffer`. Throw a ``FyreCallError`` to refuse a call.
    /// The page gets any other error as an `OperationError`. If the tab closes first, the task is cancelled.
    public func registerFunction<Result: Encodable>(
        _ name: String,
        handler: @escaping @MainActor (FyrePageCall) async throws -> Result
    ) {
        guard canRegister("function '\(name)'") else { return }
        nativeFunctions[name] = { try await handler($0) }
    }

    /// Registers a function that returns nothing. The page gets `null` when it is done.
    public func registerFunction(_ name: String, handler: @escaping @MainActor (FyrePageCall) async throws -> Void) {
        guard canRegister("function '\(name)'") else { return }
        nativeFunctions[name] = {
            try await handler($0)
            return nil
        }
    }

    /// Runs a registered native function.
    func invokeFunction(_ name: String, _ call: FyrePageCall) async throws -> FyreCallResponse {
        guard let handler = nativeFunctions[name] else {
            throw FyreCallError(.notFound, "The app has no function '\(name)'.")
        }
        return try await FyrePageJSON.response(handler(call))
    }

    // MARK: - Capabilities

    /// Registers a host capability provider keyed by its capability identifier. Pages can use it at once.
    ///
    /// Does nothing where the provider does not work, such as `FyreMotionProvider` on a Mac.
    public func registerCapability(_ provider: any FyreCapabilityProvider) {
        let id = provider.capabilityID
        guard provider.isAvailable else {
            Self.logger.info("Did not register \(id, privacy: .public), because it does not work here.")
            return
        }
        setCapability(id, to: provider)
        // A page reads what the user has picked with this one, so the two come and go together.
        if id == FyreCapabilityID.filePicker { setCapability(FyreCapabilityID.files, to: FyreFilesProvider()) }
    }

    /// Unregisters a previously registered capability provider. Pages can no longer use it.
    ///
    /// Without `fyre.filePicker`, there is no `fyre.files` either. A page can still send and read the files that a view of the
    /// app has given it.
    public func unregisterCapability(id: String) {
        setCapability(id, to: nil)
        if id == FyreCapabilityID.filePicker { setCapability(FyreCapabilityID.files, to: nil) }
    }

    private func setCapability(_ id: String, to provider: (any FyreCapabilityProvider)?) {
        capabilities[id] = provider
        for engine in engines.allObjects { engine.capabilityChanged(id: id) }
    }

    /// Returns the capability provider registered for `id`, if any.
    func capability(for id: String) -> (any FyreCapabilityProvider)? {
        capabilities[id]
    }

    /// All registered capability providers.
    var allCapabilities: [any FyreCapabilityProvider] {
        Array(capabilities.values)
    }

    // MARK: - Diagnostics & Dialect Capabilities

    /// Exact case-sensitive set of all registered element tag names.
    public var registeredElementNames: Set<String> {
        contentKinds.values.reduce(into: Set(viewBuilders.keys)) { $0.formUnion($1.elementNames) }
    }

    /// Exact case-sensitive set of all registered modifier base names across view, text,
    /// image, and shape modifier domains, and of those for content that is no view.
    public var registeredModifierNames: Set<String> {
        var names = Set<String>()
        names.reserveCapacity(
            viewModifiers.count + textModifiers.count + imageModifiers.count + shapeModifiers.count
        )
        names.formUnion(viewModifiers.keys)
        names.formUnion(textModifiers.keys)
        names.formUnion(imageModifiers.keys)
        names.formUnion(shapeModifiers.keys)
        for kind in contentKinds.values { names.formUnion(kind.modifierNames) }
        return names
    }

    /// Evaluates whether a single modifier call signature (e.g., `"glassEffect()"` or
    /// `"tabViewStyle(.sidebarAdaptable)"`) is supported by this registry and natively available
    /// on the current OS/platform.
    func supportsModifierSignature(_ query: String) -> Bool {
        Self.supportsModifierSignature(
            query,
            validatorsByName: syntaxValidators.mapValues { $0.map(\.factory) }
        )
    }

    /// Builds a sendable ``FyreDialectCapabilities`` manifest reflecting this registry's
    /// registered elements, modifiers, and a deadlock-free signature probe closure for
    /// VSS `@supports (...)` evaluation (§9.3).
    func makeDialectCapabilities() -> FyreDialectCapabilities {
        let elements = registeredElementNames
        let modifiers = registeredModifierNames
        let validatorsSnapshot: [String: [OffMainSyntaxValidator]] = syntaxValidators.mapValues { entries in
            entries.map(\.factory)
        }
        return FyreDialectCapabilities(
            dialect: "swiftui",
            supportedElements: elements,
            supportedModifiers: modifiers,
            supportsModifierSignature: { query in
                Self.supportsModifierSignature(query, validatorsByName: validatorsSnapshot)
            }
        )
    }

    /// Exact case-sensitive set of all registered native function names.
    public var registeredFunctionNames: Set<String> {
        Set(nativeFunctions.keys)
    }

    /// Exact set of all registered host capability identifiers.
    public var registeredCapabilityIDs: Set<String> {
        Set(capabilities.keys)
    }

    /// Builds a complete, deterministic ``FyreDialectManifest`` capturing every registered
    /// element (with its ``FyreElementDescriptor`` metadata), modifier, native function,
    /// and capability identifier for publication to a ``FyreEngineHost``.
    package func makeDialectManifest(
        dialect: String = "swiftui",
        contentType: String? = nil,
        vssMediaType: String? = nil
    ) -> FyreDialectManifest {
        let resolvedContentType = contentType ?? "text/\(dialect)+vml"
        let resolvedVSSMediaType = vssMediaType ?? "text/\(dialect)+vss"

        return FyreDialectManifest(
            dialect: dialect,
            contentType: resolvedContentType,
            vssMediaType: resolvedVSSMediaType,
            elements: elementDefinitions,
            modifiers: registeredModifierNames.sorted(),
            attributeReferences: attributeReferences.sorted(),
            preparedModifiers: StyleEffect.modifierNames,
            fileModifiers: ["fileImporter", "photosPicker"].filter(registeredModifierNames.contains),
            nativeFunctions: nativeFunctions.keys.sorted(),
            capabilityIDs: capabilities.keys.sorted(),
            validationMessages: FyreValidationMessage.texts(in: .current)
        )
    }

    private var elementDefinitions: [FyreElementDefinitionSpec] {
        registeredElementNames.sorted().map { tagName in
            let descriptor = elementDescriptors[tagName] ?? FyreElementDescriptor(), events = descriptor.dispatchedEvents
            return descriptor.definition(
                of: tagName,
                contextSpecificModifiers: contextSpecificModifierTags.contains(tagName),
                dispatchedEvents: events + (isControlOrLink(tagName) ? ["focus", "blur"].filter { !events.contains($0) } : [])
            )
        }
    }

    /// Which attributes of the registered elements hold a password.
    var secrets: FyreSecrets {
        if let knownSecrets { return knownSecrets }
        let secrets = FyreSecrets(elements: elementDefinitions)
        knownSecrets = secrets
        return secrets
    }

    private nonisolated static func supportsModifierSignature(
        _ query: String,
        validatorsByName: [String: [OffMainSyntaxValidator]]
    ) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let parsed = ModifierSyntaxParser.parseChains(from: trimmed, maxModifiers: 1)
        guard parsed.issues.isEmpty, !parsed.wasTruncated, parsed.calls.count == 1 else {
            return false
        }
        let call = parsed.calls[0]
        guard let validators = validatorsByName[call.name], !validators.isEmpty else {
            return false
        }
        return validators.reversed().contains { validator in
            validator(call)
        }
    }

    /// Total number of registered view tags.
    var registeredViewCount: Int {
        viewBuilders.count
    }

    /// Total number of distinct registered view modifier base names.
    var registeredViewModifierNamesCount: Int {
        viewModifiers.count
    }

    // MARK: - Standard Registry

    /// Creates a registry with all built-in SwiftUI views and modifiers, and with the capabilities that need no
    /// permission: clipboard, file picker, share and haptics, where the platform has them.
    ///
    /// To leave one out, call ``unregisterCapability(id:)``.
    public static func standard() -> FyreElementRegistry {
        let registry = FyreElementRegistry()
        registry.registerBuiltInControlTextImageViews()
        registry.registerBuiltInContainerNavShapeViews()
        for (tagName, names) in attributesOfSomeSystems {
            guard let element = registry.elementDescriptor(for: tagName) else { continue }
            registry.missingAttributes[tagName] = names.filter { !element.reads($0) }
        }
        registry.registerBuiltInModifiers()
        registry.registerBuiltInCapabilities()
        return registry
    }
}

/// What a view needs of the environment if it is a part of ``NodeContent``, because it cannot read that itself.
struct FyreElementSurroundings {
    var context = FyreRenderContext.detached
    var timeZone = TimeZone.current
    /// Only ``NodeContent`` knows this and the next one.
    var environment: FyreElementEnvironment?
    /// See ``ModifierCollection/on(_:groupZIndex:)``.
    var groupZIndex: Double?
}

/// What the style of an element, and the views in it, find in the environment.
struct FyreElementEnvironment: ViewModifier {
    let node: FyreNode
    let context: FyreRenderContext
    let zOrder: Int

    func body(content: Content) -> some View {
        content.environment(node).environment(\.fyreContext, context).environment(\.fyreZOrder, zOrder)
    }
}

/// A view that is otherwise a part of ``NodeContent``, inside of another view.
private struct PlainElement: View {
    let node: FyreNode
    let registry: FyreElementRegistry

    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.timeZone) private var timeZone

    var body: some View {
        if case .rendered(let view) = registry.renderViewResult(
            for: node, in: FyreElementSurroundings(context: fyreContext, timeZone: timeZone)
        ) {
            view
        }
    }
}
