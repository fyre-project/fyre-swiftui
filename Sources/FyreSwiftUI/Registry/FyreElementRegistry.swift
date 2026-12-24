import Foundation
import os
import SwiftUI
import FyreBridge

/// Declarative metadata describing a registered element's observed attributes,
/// form association, control-state schema, default ARIA role, template slots,
/// and JS DOM surface for inclusion in ``FyreDialectManifest``.
public struct FyreElementDescriptor: Sendable, Equatable, Hashable {
    public let observedAttributes: [String]
    public let formAssociated: Bool
    public let controlStateSchema: FyreControlStateSchema
    /// The attributes that hold the value, such as `value` and `text`. The first one that the element has counts, here and
    /// below.
    public let valueAttributes: [String]
    /// Those of them that only have to be there to mean true, such as `checked`. All others of a control that is true or
    /// false have to say `true` or `false`.
    public let presenceAttributes: [String]
    /// The value of an element that has none of them, as the first one would write it. So a `<Section>` without
    /// `isExpanded` is open. Without this, the value is empty or false, and a number is the lowest one of its range, or 0.
    public let defaultValue: String?
    /// Whether the value is a password. No style, log or saved file sees it then.
    public let valueIsSecret: Bool
    /// The attributes that hold the lowest value of a number, such as `min`.
    public let minAttributes: [String]
    /// The attributes that hold the highest value of a number, such as `max`.
    public let maxAttributes: [String]
    /// The attributes that hold the distance between two values of a number, such as `step`.
    public let stepAttributes: [String]
    /// The attributes that say something about the element, such as `required`. Selectors like `:invalid` and `:checked`
    /// follow from these. `disabled`, `aria-disabled` and `aria-invalid` mean the same for every element without this.
    public let stateAttributes: [FyreStateAttribute]
    /// The attribute that holds where the selection of a text starts, or an empty string.
    public let selectionStartAttribute: String
    /// The attribute that holds where the selection of a text ends, or an empty string.
    public let selectionEndAttribute: String
    public let defaultAriaRole: String
    public let templateSlots: [String]
    public let jsProperties: [String]
    public let jsMethods: [String]
    public let dispatchedEvents: [String]

    public init(
        observedAttributes: [String] = [],
        formAssociated: Bool = false,
        controlStateSchema: FyreControlStateSchema = .none,
        valueAttributes: [String] = [],
        presenceAttributes: [String] = [],
        defaultValue: String? = nil,
        valueIsSecret: Bool = false,
        minAttributes: [String] = [],
        maxAttributes: [String] = [],
        stepAttributes: [String] = [],
        stateAttributes: [FyreStateAttribute] = [],
        selectionStartAttribute: String = "",
        selectionEndAttribute: String = "",
        defaultAriaRole: String = "",
        templateSlots: [String] = [],
        jsProperties: [String] = [],
        jsMethods: [String] = [],
        dispatchedEvents: [String] = []
    ) {
        self.observedAttributes = observedAttributes
        self.formAssociated = formAssociated
        self.controlStateSchema = controlStateSchema
        self.valueAttributes = valueAttributes
        self.presenceAttributes = presenceAttributes
        self.defaultValue = defaultValue
        self.valueIsSecret = valueIsSecret
        self.minAttributes = minAttributes
        self.maxAttributes = maxAttributes
        self.stepAttributes = stepAttributes
        self.stateAttributes = stateAttributes
        self.selectionStartAttribute = selectionStartAttribute
        self.selectionEndAttribute = selectionEndAttribute
        self.defaultAriaRole = defaultAriaRole
        self.templateSlots = templateSlots
        self.jsProperties = jsProperties
        self.jsMethods = jsMethods
        self.dispatchedEvents = dispatchedEvents
    }
}

/// Runtime registry mapping exact case-sensitive element tag names, SwiftUI
/// modifiers, native functions, and host capabilities.
///
/// Register views, modifiers and functions before ``FyreEngine/start()``. Later calls change nothing and
/// report `FYRE-REG-001`. Capabilities can come and go at any time.
@MainActor
public final class FyreElementRegistry {
    private static let logger = Logger(subsystem: "FyreSwiftUI", category: "Registry")

    /// The 9 exact lowercase VML reserved document envelope tags (`vml`, `head`, `body`,
    /// `title`, `meta`, `link`, `script`, `style`, `template`) that dialect registries MUST NOT
    /// shadow (`client-spec`). PascalCase component tags such as `<Link>` and `<Title>`
    /// remain completely valid and distinct.
    public static let reservedEnvelopeTags: Set<String> = [
        "vml", "head", "body", "title", "meta", "link", "script", "style", "template",
    ]

    public typealias ViewBuilderClosure = @MainActor (FyreNode) -> AnyView
    public typealias ThrowingViewBuilderClosure = @MainActor (FyreNode) throws -> AnyView
    public typealias ViewModifierFactory = @MainActor (ModifierCall) throws -> AnyRuntimeViewModifier
    public typealias TextModifierFactory = @MainActor (ModifierCall) throws -> AnyRuntimeTextModifier
    public typealias ImageModifierFactory = @MainActor (ModifierCall) throws -> AnyRuntimeImageModifier
    public typealias ShapeModifierFactory = @MainActor (ModifierCall) throws -> AnyRuntimeShapeModifier
    private typealias OffMainSyntaxValidator = @Sendable (ModifierCall) -> Bool

    /// Result of attempting to render a registered view for a ``FyreNode``.
    public enum ViewRenderResult {
        /// A registered view builder succeeded and produced a view.
        case rendered(AnyView)
        /// A registered view builder threw an error and degraded to a children fallback.
        case failedFallback(AnyView)
        /// No view builder is registered for the node's exact case-sensitive tag name.
        case unknown
    }

    private struct RegisteredFactory<Factory> {
        let typeID: ObjectIdentifier
        let factory: Factory
    }

    private var viewBuilders: [String: ThrowingViewBuilderClosure] = [:]
    private var lowercasedViewTags: [String: String] = [:]
    private var contextSpecificModifierTags: Set<String> = []
    /// The elements that are always exactly one view.
    private var oneViewTags: Set<String> = []
    /// Those of them that can have a style for the list around them.
    private var rowStyleTags: Set<String> = []
    private var elementDescriptors: [String: FyreElementDescriptor] = [:] {
        didSet { knownSecrets = nil }
    }
    private var knownSecrets: FyreSecrets?
    private var viewModifiers: [String: [RegisteredFactory<ViewModifierFactory>]] = [:]
    private var textModifiers: [String: [RegisteredFactory<TextModifierFactory>]] = [:]
    private var imageModifiers: [String: [RegisteredFactory<ImageModifierFactory>]] = [:]
    private var shapeModifiers: [String: [RegisteredFactory<ShapeModifierFactory>]] = [:]
    private var attributeReferences: Set<String> = []
    private var syntaxValidators: [String: [RegisteredFactory<OffMainSyntaxValidator>]] = [:]
    private var nativeFunctions: [String: @MainActor (FyrePageCall) async throws -> (any Encodable)?] = [:]
    private var capabilities: [String: any FyreCapabilityProvider] = [:]
    /// The engines to tell about capabilities that come or go.
    private let engines = NSHashTable<FyreEngine>.weakObjects()
    /// How many starts of an engine are running or have succeeded.
    private var startCount = 0

    /// Monotonically incremented whenever any modifier is registered on this registry.
    public private(set) var modifierGeneration: UInt64 = 0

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

    /// Registers a throwing view builder closure for an exact case-sensitive tag name.
    ///
    /// Rejects names that no page can write, and the 9 exact lowercase reserved VML envelope tags
    /// (`reservedEnvelopeTags`), with diagnostic `FYRE-TAG-004`. PascalCase tags such as `<Link>` and `<Title>`
    /// are fine.
    /// Any error thrown during view construction is caught centrally by ``renderView(for:onError:)``
    /// so malformed markup or add-on errors degrade gracefully without crashing the app.
    public func registerThrowingView(
        _ tagName: String,
        contextSpecificModifiers: Bool = false,
        descriptor: FyreElementDescriptor? = nil,
        builder: @escaping ThrowingViewBuilderClosure
    ) {
        if Self.reservedEnvelopeTags.contains(tagName) {
            FyreDiagnostics.emit(
                code: .tag004,
                message: "Rejected registration of reserved lowercase VML envelope tag '<\(tagName)>'.",
                hint: "Use a PascalCase component tag name (such as '<Link>' or '<Title>') instead of shadowing reserved lowercase VML envelope tags."
            )
            return
        }
        // The engine refuses to start with such a name.
        guard tagName.wholeMatch(of: /[A-Za-z_:][A-Za-z0-9_:.-]*/) != nil else {
            FyreDiagnostics.emit(
                code: .tag004,
                message: "Did not register the element '<\(tagName)>', because no page can write this name.",
                hint: "Begin with a letter, and use only letters, digits, '-', '_', '.' and ':', as in 'Map3D'."
            )
            return
        }
        guard canRegister("element '<\(tagName)>'") else { return }
        viewBuilders[tagName] = builder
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
    }

    /// Registers a typed throwing SwiftUI view factory for an exact case-sensitive tag name.
    public func registerThrowingView<V: View>(
        _ tagName: String,
        contextSpecificModifiers: Bool = false,
        descriptor: FyreElementDescriptor? = nil,
        _ make: @escaping @MainActor (FyreNode) throws -> V
    ) {
        registerThrowingView(
            tagName,
            contextSpecificModifiers: contextSpecificModifiers,
            descriptor: descriptor
        ) { node in
            AnyView(try make(node))
        }
        noteOneView(V.self, for: tagName)
    }

    /// Registers a view builder closure for an exact case-sensitive tag name.
    ///
    /// Prefer ``registerView(_:contextSpecificModifiers:descriptor:_:)``. An `AnyView` can hold any number of views, so
    /// a `<List>` has to build every row with such an element at once to count its rows.
    public func registerView(
        _ tagName: String,
        contextSpecificModifiers: Bool = false,
        descriptor: FyreElementDescriptor? = nil,
        builder: @escaping ViewBuilderClosure
    ) {
        registerThrowingView(
            tagName,
            contextSpecificModifiers: contextSpecificModifiers,
            descriptor: descriptor
        ) { node in
            builder(node)
        }
    }

    /// Registers a typed SwiftUI view factory for an exact case-sensitive tag name.
    ///
    /// If people can change a value in the element, `descriptor` has to say what kind of value it is, and which attributes
    /// hold it. The engine then reads these attributes, and the view gets the value from ``FyreNode/controlState``:
    ///
    /// ```swift
    /// registry.registerView(
    ///     "StarRating",
    ///     descriptor: FyreElementDescriptor(
    ///         controlStateSchema: .numeric,
    ///         valueAttributes: ["stars", "value"], // The first one that the element has counts.
    ///         maxAttributes: ["max"],
    ///         stateAttributes: [FyreStateAttribute(.invalid, "error")],
    ///         jsProperties: ["stars"] // Under the first one, a script finds the value.
    ///     )
    /// ) { node in StarRating(node: node) }
    /// ```
    ///
    /// The page writes `<StarRating stars="4" max="5"/>`, and the view reads `.numeric(value: 4, max: 5)`. It reports a
    /// change with ``FyreTabSession/editControl(_:state:isFinal:)``. With `error`, the page can say that the value is wrong,
    /// and `StarRating:invalid` matches in a stylesheet. A field for a password also needs `valueIsSecret: true`, so that
    /// no style, log or saved file sees what is typed there.
    ///
    /// Without `stars` and `value`, the value is 0, or what `defaultValue` says. The engine warns the author of the page
    /// about a value that it cannot read, such as `stars="many"`. For the schema `.checked`, an attribute has to say `true`
    /// or `false`. If it only has to be there, such as `checked`, name it in `presenceAttributes`, too.
    public func registerView<V: View>(
        _ tagName: String,
        contextSpecificModifiers: Bool = false,
        descriptor: FyreElementDescriptor? = nil,
        _ make: @escaping @MainActor (FyreNode) -> V
    ) {
        registerView(
            tagName,
            contextSpecificModifiers: contextSpecificModifiers,
            descriptor: descriptor
        ) { node in
            AnyView(make(node))
        }
        noteOneView(V.self, for: tagName)
    }

    private func noteOneView<V: View>(_ type: V.Type, for tagName: String) {
        // A reserved tag, or one that came too late, has no builder.
        guard viewBuilders[tagName] != nil, type.isOneView else { return }
        oneViewTags.insert(tagName)
        if type.hasRowStyle { rowStyleTags.insert(tagName) }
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
    public func elementDescriptor(for tagName: String) -> FyreElementDescriptor? {
        elementDescriptors[tagName]
    }

    /// Reports a value of a control that is no number, or neither true nor false. The engine reads the value, but says
    /// nothing about a wrong one.
    func reportWrongValue(of node: FyreNode, session: FyreTabSession?) {
        guard let control = elementDescriptors[node.tagName], !control.valueAttributes.isEmpty else { return }
        func check(_ attributes: [String], _ read: (String) -> Void) {
            if let name = attributes.first(where: { node.attributeValue(for: $0) != nil }) { read(name) }
        }
        switch control.controlStateSchema {
        case .checked:
            // `checked` only has to be there, but `isOn` has to say it (VML 3.4).
            check(control.valueAttributes) { _ = node.bool(for: $0, isPresence: !$0.hasPrefix("is"), session: session) }
        case .numeric:
            for attributes in [control.valueAttributes, control.minAttributes, control.maxAttributes, control.stepAttributes] {
                check(attributes) { _ = node.finiteDouble(for: $0, session: session) }
            }
        case .none, .text, .selection, .date, .multiDate, .color:
            break
        }
    }

    /// Renders a registered view for `node` using exact case-sensitive tag lookup
    /// inside a central error boundary, distinguishing successful renders from
    /// thrown-builder fallbacks and unregistered tags.
    public func renderViewResult(
        for node: FyreNode,
        onError: (@MainActor (any Error) -> Void)? = nil
    ) -> ViewRenderResult {
        if node.tagName == "body" { return .rendered(AnyView(PageBody(node: node))) }
        guard let builder = viewBuilders[node.tagName] else {
            return .unknown
        }
        do {
            return .rendered(try builder(node))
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
    public func renderView(
        for node: FyreNode,
        onError: (@MainActor (any Error) -> Void)? = nil
    ) -> AnyView? {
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
    public func hasView(for tagName: String) -> Bool {
        viewBuilders[tagName] != nil
    }

    /// Returns a registered tag name matching `tagName` case-insensitively in O(1), if one exists
    /// with different casing (never suggests an exact-case already-registered tag).
    public func suggestedViewTag(for tagName: String) -> String? {
        guard viewBuilders[tagName] == nil,
              let candidate = lowercasedViewTags[tagName.lowercased()],
              candidate != tagName
        else {
            return nil
        }
        return candidate
    }

    /// Returns `true` if any modifier (view, text, image, or shape) is registered under `name`.
    public func hasAnyModifier(named name: String) -> Bool {
        viewModifiers[name] != nil
            || textModifiers[name] != nil
            || imageModifiers[name] != nil
            || shapeModifiers[name] != nil
    }

    /// Returns `true` if the view for `tagName` applies its own context-specific
    /// modifiers (such as `Text`, `Image`, or `Shape` views).
    public func isContextSpecificModifierView(_ tagName: String) -> Bool {
        contextSpecificModifierTags.contains(tagName)
    }

    // MARK: - Modifier Registration & O(1) Resolution

    /// Registers a generic ``RuntimeViewModifier`` indexed by its `baseName`.
    public func registerViewModifier<M: RuntimeViewModifier>(_ type: M.Type) {
        guard canRegister("modifier '\(M.baseName)'") else { return }
        let typeID = ObjectIdentifier(type)
        var list = viewModifiers[M.baseName] ?? []
        list.removeAll { $0.typeID == typeID }
        list.append(RegisteredFactory<ViewModifierFactory>(typeID: typeID) { syntax in
            AnyRuntimeViewModifier(try M(syntax: syntax))
        })
        viewModifiers[M.baseName] = list
        attributeReferences.formUnion(M.attributeReferences.map { "\(M.baseName).\($0)" })
        registerSyntaxValidator(name: M.baseName, typeID: typeID) { syntax in
            (try? M(syntax: syntax)) != nil
        }
        modifierGeneration &+= 1
    }

    /// Whether an argument takes the name of an attribute, not its value. `argument` is its label, or its index.
    func takesAttributeName(_ argument: String, of modifier: String) -> Bool {
        attributeReferences.contains("\(modifier).\(argument)")
    }

    /// Registers a ``RuntimeTextModifier`` indexed by its `baseName`.
    public func registerTextModifier<M: RuntimeTextModifier>(_ type: M.Type) {
        guard canRegister("modifier '\(M.baseName)'") else { return }
        let typeID = ObjectIdentifier(type)
        var list = textModifiers[M.baseName] ?? []
        list.removeAll { $0.typeID == typeID }
        list.append(RegisteredFactory<TextModifierFactory>(typeID: typeID) { syntax in
            AnyRuntimeTextModifier(try M(syntax: syntax))
        })
        textModifiers[M.baseName] = list
        registerSyntaxValidator(name: M.baseName, typeID: typeID) { syntax in
            (try? M(syntax: syntax)) != nil
        }
        modifierGeneration &+= 1
    }

    /// Registers a ``RuntimeImageModifier`` indexed by its `baseName`.
    public func registerImageModifier<M: RuntimeImageModifier>(_ type: M.Type) {
        guard canRegister("modifier '\(M.baseName)'") else { return }
        let typeID = ObjectIdentifier(type)
        var list = imageModifiers[M.baseName] ?? []
        list.removeAll { $0.typeID == typeID }
        list.append(RegisteredFactory<ImageModifierFactory>(typeID: typeID) { syntax in
            AnyRuntimeImageModifier(try M(syntax: syntax))
        })
        imageModifiers[M.baseName] = list
        registerSyntaxValidator(name: M.baseName, typeID: typeID) { syntax in
            (try? M(syntax: syntax)) != nil
        }
        modifierGeneration &+= 1
    }

    /// Registers a ``RuntimeShapeModifier`` indexed by its `baseName`.
    public func registerShapeModifier<M: RuntimeShapeModifier>(_ type: M.Type) {
        guard canRegister("modifier '\(M.baseName)'") else { return }
        let typeID = ObjectIdentifier(type)
        var list = shapeModifiers[M.baseName] ?? []
        list.removeAll { $0.typeID == typeID }
        list.append(RegisteredFactory<ShapeModifierFactory>(typeID: typeID) { syntax in
            AnyRuntimeShapeModifier(try M(syntax: syntax))
        })
        shapeModifiers[M.baseName] = list
        registerSyntaxValidator(name: M.baseName, typeID: typeID) { syntax in
            (try? M(syntax: syntax)) != nil
        }
        modifierGeneration &+= 1
    }

    private func registerSyntaxValidator(
        name: String,
        typeID: ObjectIdentifier,
        validator: @escaping OffMainSyntaxValidator
    ) {
        var list = syntaxValidators[name] ?? []
        list.removeAll { $0.typeID == typeID }
        list.append(RegisteredFactory<OffMainSyntaxValidator>(typeID: typeID, factory: validator))
        syntaxValidators[name] = list
    }

    /// Resolves a view modifier in O(1) by its `baseName`, preferring later registrations
    /// so custom overrides take precedence over built-ins.
    public func resolveViewModifier(
        named name: String,
        syntax: ModifierCall
    ) -> AnyRuntimeViewModifier? {
        resolveViewModifierWithDiagnostic(named: name, syntax: syntax).modifier
    }

    /// Resolves a view modifier in O(1) and returns the highest-precedence parse error when registered factories reject `syntax`.
    public func resolveViewModifierWithDiagnostic(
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
    public func resolveTextModifier(
        named name: String,
        syntax: ModifierCall
    ) -> AnyRuntimeTextModifier? {
        resolveTextModifierWithDiagnostic(named: name, syntax: syntax).modifier
    }

    /// Resolves a text modifier in O(1) and returns the highest-precedence parse error when registered factories reject `syntax`.
    public func resolveTextModifierWithDiagnostic(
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
    public func resolveImageModifier(
        named name: String,
        syntax: ModifierCall
    ) -> AnyRuntimeImageModifier? {
        resolveImageModifierWithDiagnostic(named: name, syntax: syntax).modifier
    }

    /// Resolves an image modifier in O(1) and returns the highest-precedence parse error when registered factories reject `syntax`.
    public func resolveImageModifierWithDiagnostic(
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
    public func resolveShapeModifier(
        named name: String,
        syntax: ModifierCall
    ) -> AnyRuntimeShapeModifier? {
        resolveShapeModifierWithDiagnostic(named: name, syntax: syntax).modifier
    }

    /// Resolves a shape modifier in O(1) and returns the highest-precedence parse error when registered factories reject `syntax`.
    public func resolveShapeModifierWithDiagnostic(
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
    /// Without `fyre.filePicker`, there is no `fyre.files` either.
    public func unregisterCapability(id: String) {
        setCapability(id, to: nil)
        if id == FyreCapabilityID.filePicker { setCapability(FyreCapabilityID.files, to: nil) }
    }

    private func setCapability(_ id: String, to provider: (any FyreCapabilityProvider)?) {
        capabilities[id] = provider
        for engine in engines.allObjects { engine.capabilityChanged(id: id) }
    }

    /// Returns the capability provider registered for `id`, if any.
    public func capability(for id: String) -> (any FyreCapabilityProvider)? {
        capabilities[id]
    }

    /// All registered capability providers.
    public var allCapabilities: [any FyreCapabilityProvider] {
        Array(capabilities.values)
    }

    // MARK: - Diagnostics & Dialect Capabilities

    /// Exact case-sensitive set of all registered element tag names.
    public var registeredElementNames: Set<String> {
        Set(viewBuilders.keys)
    }

    /// Exact case-sensitive set of all registered modifier base names across view, text,
    /// image, and shape modifier domains.
    public var registeredModifierNames: Set<String> {
        var names = Set<String>()
        names.reserveCapacity(
            viewModifiers.count + textModifiers.count + imageModifiers.count + shapeModifiers.count
        )
        names.formUnion(viewModifiers.keys)
        names.formUnion(textModifiers.keys)
        names.formUnion(imageModifiers.keys)
        names.formUnion(shapeModifiers.keys)
        return names
    }

    /// Evaluates whether a single modifier call signature (e.g., `"glassEffect()"` or
    /// `"tabViewStyle(.sidebarAdaptable)"`) is supported by this registry and natively available
    /// on the current OS/platform.
    public func supportsModifierSignature(_ query: String) -> Bool {
        supportsModifierSignature(
            query,
            nativeLiquidGlassAvailable: Self.isNativeLiquidGlassAvailable
        )
    }

    internal func supportsModifierSignature(
        _ query: String,
        nativeLiquidGlassAvailable: Bool
    ) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let parsed = ModifierSyntaxParser.parseChains(from: trimmed, maxModifiers: 1)
        guard parsed.issues.isEmpty, !parsed.wasTruncated, parsed.calls.count == 1 else {
            return false
        }
        let call = parsed.calls[0]
        guard ParsedModifier(call, registry: self).didResolve else {
            return false
        }
        return Self.isModifierSignatureAvailableOnCurrentPlatform(
            call,
            nativeLiquidGlassAvailable: nativeLiquidGlassAvailable
        )
    }

    /// Builds a sendable ``FyreDialectCapabilities`` manifest reflecting this registry's
    /// registered elements, modifiers, and a deadlock-free signature probe closure for
    /// VSS `@supports (...)` evaluation (§9.3).
    public func makeDialectCapabilities() -> FyreDialectCapabilities {
        makeDialectCapabilities(nativeLiquidGlassAvailable: Self.isNativeLiquidGlassAvailable)
    }

    internal func makeDialectCapabilities(
        nativeLiquidGlassAvailable: Bool
    ) -> FyreDialectCapabilities {
        let elements = registeredElementNames
        var modifiers = registeredModifierNames
        if !nativeLiquidGlassAvailable {
            modifiers.subtract([
                "glassEffect",
                "glassEffectID",
                "glassEffectTransition",
                "glassEffectUnion",
            ])
        }
        let validatorsSnapshot: [String: [OffMainSyntaxValidator]] = syntaxValidators.mapValues { entries in
            entries.map(\.factory)
        }
        return FyreDialectCapabilities(
            dialect: "swiftui",
            supportedElements: elements,
            supportedModifiers: modifiers,
            supportsModifierSignature: { [weak self] query in
                if Thread.isMainThread {
                    return MainActor.assumeIsolated {
                        if let self {
                            return self.supportsModifierSignature(
                                query,
                                nativeLiquidGlassAvailable: nativeLiquidGlassAvailable
                            )
                        }
                        return Self.evaluateOffMainModifierSignature(
                            query,
                            validatorsByName: validatorsSnapshot,
                            nativeLiquidGlassAvailable: nativeLiquidGlassAvailable
                        )
                    }
                }
                return Self.evaluateOffMainModifierSignature(
                    query,
                    validatorsByName: validatorsSnapshot,
                    nativeLiquidGlassAvailable: nativeLiquidGlassAvailable
                )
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
    public func makeDialectManifest(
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
            nativeFunctions: nativeFunctions.keys.sorted(),
            capabilityIDs: capabilities.keys.sorted()
        )
    }

    private var elementDefinitions: [FyreElementDefinitionSpec] {
        viewBuilders.keys.sorted().map { tagName in
            let descriptor = elementDescriptors[tagName]
            return FyreElementDefinitionSpec(
                tagName: tagName,
                observedAttributes: descriptor?.observedAttributes ?? [],
                formAssociated: descriptor?.formAssociated ?? false,
                controlStateSchema: descriptor?.controlStateSchema ?? .none,
                valueAttributes: descriptor?.valueAttributes ?? [],
                presenceAttributes: descriptor?.presenceAttributes ?? [],
                defaultValue: descriptor?.defaultValue,
                valueIsSecret: descriptor?.valueIsSecret ?? false,
                minAttributes: descriptor?.minAttributes ?? [],
                maxAttributes: descriptor?.maxAttributes ?? [],
                stepAttributes: descriptor?.stepAttributes ?? [],
                stateAttributes: descriptor?.stateAttributes ?? [],
                selectionStartAttribute: descriptor?.selectionStartAttribute ?? "",
                selectionEndAttribute: descriptor?.selectionEndAttribute ?? "",
                defaultAriaRole: descriptor?.defaultAriaRole ?? "",
                templateSlots: descriptor?.templateSlots ?? [],
                contextSpecificModifiers: contextSpecificModifierTags.contains(tagName),
                jsProperties: descriptor?.jsProperties ?? [],
                jsMethods: descriptor?.jsMethods ?? [],
                dispatchedEvents: descriptor?.dispatchedEvents ?? []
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

    /// Whether native SwiftUI Liquid Glass (`glassEffect`, `glassEffectID`, `glassEffectUnion`,
    /// `glassEffectTransition`) is available on the running OS/platform (excluding pre-26 fallbacks
    /// and visionOS).
    public nonisolated static var isNativeLiquidGlassAvailable: Bool {
        #if !os(visionOS)
        if #available(iOS 26.0, macOS 26.0, tvOS 26.0, watchOS 26.0, *) {
            return true
        }
        #endif
        return false
    }

    private nonisolated static func evaluateOffMainModifierSignature(
        _ query: String,
        validatorsByName: [String: [OffMainSyntaxValidator]],
        nativeLiquidGlassAvailable: Bool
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
        let didResolve = validators.reversed().contains { validator in
            validator(call)
        }
        guard didResolve else { return false }
        return isModifierSignatureAvailableOnCurrentPlatform(
            call,
            nativeLiquidGlassAvailable: nativeLiquidGlassAvailable
        )
    }

    private nonisolated static func isModifierSignatureAvailableOnCurrentPlatform(
        _ call: ModifierCall,
        nativeLiquidGlassAvailable: Bool = isNativeLiquidGlassAvailable
    ) -> Bool {
        switch call.name {
        case "glassEffect", "glassEffectID", "glassEffectTransition", "glassEffectUnion":
            return nativeLiquidGlassAvailable
        default:
            return true
        }
    }

    /// Total number of registered view tags.
    public var registeredViewCount: Int {
        viewBuilders.count
    }

    /// Total number of distinct registered view modifier base names.
    public var registeredViewModifierNamesCount: Int {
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
        registry.registerBuiltInModifiers()
        registry.registerBuiltInCapabilities()
        return registry
    }
}
