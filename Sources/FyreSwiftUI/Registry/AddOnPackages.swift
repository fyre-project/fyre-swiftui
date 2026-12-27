import SwiftUI
import FyreBridge

// What the add-on packages of this repository can use, such as the one for charts, in addition to what every app can. None of it is public.

// MARK: - Attributes as Arguments

extension FyreElementRegistry {
    /// Registers an element that is no view, and whose attributes are written like the arguments of its initializer in Swift:
    /// `<BarMark x='.value("Day", "Monday")' y='.value("Orders", 12)'/>`.
    package func registerContent<Content>(
        _ tagName: String, _ make: @escaping @MainActor (_ attributes: FyreArguments, _ page: FyreRenderContext) throws -> Content
    ) {
        registerContent(tagName) { node, page in
            try FyreArguments(attributesOf: node).read { try make($0, page) }
        }
    }
}

extension FyreNode {
    /// Whether there is anything to see inside, apart from the elements in templates.
    package var hasViews: Bool { !renderableNonTemplateChildren().isEmpty }

    /// What the attribute `name` says, read like an argument in Swift. A name alone stands for a member: `red` for `.red`. What cannot be read
    /// is a text.
    ///
    /// It is only read again when it changes: when one mark of a chart changes, the chart asks all of them.
    func expression(for name: String) -> ModifierExpr? {
        guard let text = attributeValue(for: name) else { return nil }
        if let known = expressions[name], known.text == text { return known.expression }
        let expression: ModifierExpr = switch ModifierSyntaxParser.parseExpression(text) {
        case .identifier(let name): .member(name: name)
        case let expression?: expression
        case nil: .string(text)
        }
        expressions[name] = (text, expression)
        return expression
    }
}

// MARK: - Types of Another Framework

/// A type that only an add-on package knows, such as `InterpolationMethod` of Swift Charts.
///
/// It throws an error if it is what the page means, but with a wrong argument, and is `nil` for everything else.
package protocol AddOnValue {
    @MainActor init?(_ syntax: FyreSyntax) throws
}

/// An argument as the page writes it, such as `.catmullRom(alpha: 0.5)`.
@MainActor
package struct FyreSyntax {
    let expression: ModifierExpr

    init(expression: ModifierExpr) { self.expression = expression }

    /// Reads a text that is written like an argument in Swift.
    package init?(_ text: String) {
        guard let expression = ModifierSyntaxParser.parseExpression(text) else { return nil }
        self.init(expression: expression)
    }

    /// `monotone` for `.monotone`.
    package var member: String? { expression.memberName() }

    /// The values in an array.
    package var elements: [FyreSyntax]? {
        if case .array(let elements) = expression { elements.map(FyreSyntax.init) } else { nil }
    }

    /// The two ends of a range, and whether it holds the upper one, too.
    package var range: (lower: FyreSyntax, upper: FyreSyntax, isClosed: Bool)? {
        guard case .infix(let lower, let sign, let upper) = expression, sign == "..." || sign == "..<" else { return nil }
        return (FyreSyntax(expression: lower), FyreSyntax(expression: upper), sign == "...")
    }

    /// Each call of a chain by itself: `.dateTime` and `.month(.wide)` for `.dateTime.month(.wide)`.
    package var chain: [FyreSyntax] {
        var steps: [ModifierExpr] = [], next: ModifierExpr? = expression
        while let step = next {
            switch step {
            case .member(let base, let name):
                steps.append(.member(name: name))
                next = base
            case .call(let call):
                guard case .member(let base, let name) = call.callee else { fallthrough }
                steps.append(.call(ModifierCall(callee: .member(name: name), arguments: call.arguments)))
                next = base
            default:
                steps.append(step)
                next = nil
            }
        }
        return steps.reversed().map(FyreSyntax.init)
    }

    /// This, as a type of Swift or SwiftUI.
    package func value<Value: FyreStyleValue>(as type: Value.Type = Value.self) -> Value? {
        (type as? any SyntaxConvertible.Type)?.init(syntax: expression) as? Value
    }

    /// Whether this is a call of `name`.
    package func isCall(_ name: String) -> Bool { expression.callValue?.name == name }

    /// What `make` makes of the arguments, if this is a call of `name`: `.ratio(0.5)`, or `Date("2026-12-26", strategy: .iso8601)`. A name alone, such as
    /// `.ratio`, is a call without arguments.
    package func call<Result>(_ name: String, _ make: (FyreArguments) throws -> Result) throws -> Result? {
        let call: ModifierCall
        switch expression {
        case .call(let found) where found.name == name: call = found
        case .member(_, name): call = ModifierCall(callee: expression)
        default: return nil
        }
        return try FyreArguments(call).read(by: make)
    }
}

extension Array: AddOnValue where Element: AddOnValue {
    package init?(_ syntax: FyreSyntax) throws {
        guard let elements = syntax.elements else { return nil }
        self = []
        for element in elements {
            guard let value = try Element(element) else { return nil }
            append(value)
        }
    }
}

extension FyreArguments {
    package func value<Value: AddOnValue>(_ label: String, as type: Value.Type = Value.self) throws -> Value {
        try required(label, valueIfPresent(label))
    }

    package func valueIfPresent<Value: AddOnValue>(_ label: String, as type: Value.Type = Value.self) throws -> Value? {
        try read(label) { try Value(FyreSyntax(expression: $0.expression)) }
    }

    package func value<Value: AddOnValue>(at position: Int, as type: Value.Type = Value.self) throws -> Value {
        try required(name(of: position), valueIfPresent(at: position))
    }

    package func valueIfPresent<Value: AddOnValue>(at position: Int, as type: Value.Type = Value.self) throws -> Value? {
        try read(at: position) { try Value(FyreSyntax(expression: $0.expression)) }
    }
}

extension Date {
    /// Reads a date as every page writes it (client-spec 3.4), such as `2026-12-26` or `2026-12-26T18:30`.
    package init?(inPage text: String) {
        guard let date = FyreDates(in: .current).read(text) else { return nil }
        self = date
    }

    /// The text for an event, by the same rules. It only has seconds if there are any.
    package var inPage: String {
        let dates = FyreDates(in: .current)
        guard dates.calendar.component(.second, from: self) > 0 else { return dates.write(self, .dayAndTime) }
        return "\(dates.write(self, .day))T\(dates.write(self, .timeWithSeconds))"
    }
}

// MARK: - What Else a Page Says

extension FyreRenderContext {
    /// Each call of a modifier in the style of `node`, for example to look at the value in a `foregroundStyle(by:)`.
    @MainActor
    package func calls(of modifier: String, on node: FyreNode) -> [FyreArguments] {
        guard node.hasEffectiveStyle, let modifierParser else { return [] }
        return modifierParser.calls(for: node).calls.filter { $0.name == modifier }.map { FyreArguments($0, of: node) }
    }

    /// One attribute of a view, written like an argument in Swift. If it is wrong, the view goes on without it, and the author of the page reads why.
    @MainActor
    package func argument<Value: AddOnValue>(_ name: String, of node: FyreNode, as type: Value.Type = Value.self) -> Value? {
        read(name, of: node) { try $0.valueIfPresent(name) }
    }

    @MainActor
    package func argument<Value: FyreStyleValue>(_ name: String, of node: FyreNode, as type: Value.Type = Value.self) -> Value? {
        read(name, of: node) { try $0.valueIfPresent(name) }
    }

    @MainActor
    private func read<Value>(_ name: String, of node: FyreNode, _ read: (FyreArguments) throws -> Value?) -> Value? {
        do {
            return try FyreArguments(attributesOf: node).read(by: read)
        } catch {
            FyreDiagnostics.emit(
                code: .attr001, message: "Ignored an attribute: \(error.localizedDescription)", hint: "Look at '\(name)' of <\(node.tagName)>.",
                node: node, session: session, dedupeKey: "add-on-attr:\(node.id):\(name):\(node.attributeValue(for: name) ?? "")",
                deferSessionRecord: true
            )
            return nil
        }
    }

    /// Sends the event that the page has named in a modifier, such as `moved` in `onMapCameraChange(perform: moved)`.
    @MainActor
    package func send(_ event: FyreEventName, _ detail: some Encodable, isFromUser: Bool = false) {
        guard let node, let data = try? JSONEncoder().encode(detail) else { return }
        dispatchCustomEvent(node.id, name: event.rawValue, detailJSON: String(decoding: data, as: UTF8.self), isFromUser: isFromUser)
    }

    /// Whether the page may use a capability of the app, such as `fyre.geolocation`. A view that asks in its `body` is updated when that changes.
    @MainActor
    package func mayUse(_ capability: String) -> Bool {
        guard let session else { return false }
        return session.engine.offers(capability, to: session.pageURL)
    }

    /// Tells the author of the page what is missing without a capability, once for each `node`.
    @MainActor
    package func reportMissing(_ capability: String, on node: FyreNode, _ message: String, hint: String) {
        FyreDiagnostics.emit(
            code: .call001, message: message, hint: hint, node: node, session: session, dedupeKey: "add-on-capability:\(capability):\(node.id)",
            deferSessionRecord: true
        )
    }

    /// Tells the author of the page why a modifier is left out, if only its `body` can find that.
    @MainActor
    package func leaveOut(_ modifier: String, because reason: String) {
        FyreDiagnostics.emit(
            code: .mod002, message: "\(modifier) is left out: \(reason)", hint: "Look at its arguments, and at the values of the elements inside.",
            node: node, session: session, dedupeKey: "add-on:\(node?.id ?? 0):\(modifier):\(reason)", deferSessionRecord: true
        )
    }
}

// MARK: - Templates

extension FyreTemplate {
    /// The elements in the template, for a modifier that takes no views but content of another type, such as `chartXAxis(content: :axis)`.
    ///
    /// `page` is the one around the modifier. Call this in the `body` of the modifier. SwiftUI then updates it when one of these elements
    /// changes.
    @MainActor
    package func content<Content>(in page: FyreRenderContext, as type: Content.Type = Content.self) -> [FyreContent<Content>] {
        guard let node = element ?? page.node else { return [] }
        ViewReference.reportMissingTemplate(name, of: node, in: page.session)
        return page.withNode(node).content(of: node, in: name)
    }
}

// MARK: - Views in a Chart

// Swift Charts of version 26 builds a view in a chart once without anything from around the chart, to find out how large it is. A label of an axis never
// gets more. So the views bring their page along. Swift Charts also asks for the size only once, until the `body` around it gives it another view. So on
// version 26, that `body` follows the elements in the view, too, and the view has their state as a value.

extension FyreTemplate {
    /// The elements in the template, for a part of a chart. Call this in the `body` that makes the chart. `page` is the one around the modifier.
    @MainActor
    package func views(in page: FyreRenderContext) -> some View {
        let node = element ?? page.node
        return inChart(of: node.map(page.withNode) ?? page, showing: node?.childNodes(in: name) ?? [])
    }
}

extension FyreRenderContext {
    /// The children of `node`, for a part of a chart. Call this in the `body` that makes the chart.
    @MainActor
    package func views(of node: FyreNode) -> some View {
        node.childrenViews().inChart(of: withNode(node), showing: node.children)
    }
}

/// Whatever can change the size of an element.
private struct ElementInChart: Equatable {
    let id: FyreNodeID
    let text: String
    let attributes: [String: String]
    let style: [String]?
    let control: FyreControlState

    /// These elements and those inside.
    @MainActor
    static func all(_ elements: [FyreNode]) -> [Self] {
        var all: [Self] = [], rest = elements
        while let node = rest.popLast() {
            all.append(Self(
                id: node.id, text: node.textValue, attributes: node.attributes, style: node.resolvedStyleStatements, control: node.controlState
            ))
            rest += node.children
        }
        return all
    }
}

extension EnvironmentValues {
    /// No view reads it. With another value, the view is another one for Swift Charts of version 26.
    @Entry fileprivate var elementsInChart: [ElementInChart] = []
}

extension View {
    @MainActor
    fileprivate func inChart(of page: FyreRenderContext, showing elements: @autoclosure () -> [FyreNode]) -> some View {
        var state: [ElementInChart] = []
        if #unavailable(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0) { state = ElementInChart.all(elements()) }
        return environment(\.elementsInChart, state)
            .environment(page.node)
            .environment(page.session)
            .environment(page.engine)
            .environment(page.modifierParser)
            .environment(\.fyreNamespace, page.namespace)
            .environment(\.fyreIsFrozenSnapshot, page.isFrozenSnapshot)
            .environment(\.fyreContext, page)
    }
}

// MARK: - What the User Chooses

extension FyreElementRegistry {
    /// Registers a modifier like ``registerViewModifier(_:_:)``, where some arguments name an attribute instead of giving its value. The modifier reads
    /// them with ``FyreArguments/choice(_:)``.
    package func registerViewModifier<Modifier: ViewModifier>(
        _ name: String, attributes labels: [String], _ make: @escaping @MainActor (FyreArguments) throws -> Modifier
    ) {
        registerViewModifier(name, make)
        noteAttributeReferences(labels, of: name)
    }
}

/// The attribute that says what the user has chosen, as in `chartXSelection(value: attr(day))`.
///
/// Only the page changes it. When the user chooses something else, the page hears that with `change`.
package struct FyreChoice {
    let attribute: NodeAttributeReference<String?>

    /// What the attribute says now. Call this in the `body` of the modifier, which `page` is around.
    @MainActor
    package func text(in page: FyreRenderContext) -> String? {
        page.node.flatMap(attribute.text)
    }

    /// Tells the page what the user has chosen, if it does not know that yet.
    @MainActor
    package func tell(_ value: (some Encodable)?, isInAttribute: Bool, in page: FyreRenderContext) {
        guard let node = page.node, let session = page.session else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        guard let data = try? encoder.encode(value) else { return }
        let json = String(decoding: data, as: UTF8.self)
        // SwiftUI chooses the same value again with each move of the pointer. The page hears of that once, until it changes the attribute.
        guard node.toldValues[attribute.attributeName] != json else { return }
        attribute.report(json: json, isInAttribute: isInAttribute, to: node, in: session, isFromUser: true)
    }
}

extension FyreArguments {
    /// The attribute that the argument with this label names, as in `value: attr(day)`. The modifier has to be registered with this label.
    package func choice(_ label: String) throws -> FyreChoice {
        try required(label, choiceIfPresent(label))
    }

    package func choiceIfPresent(_ label: String) throws -> FyreChoice? {
        try read(label) { argument in
            guard let attribute = NodeAttributeReference<String?>(syntax: argument.expression) else {
                throw ModifierParseError.invalidArgumentValue(
                    modifier: name, argument: label, reason: "expected an attribute, such as attr(day)"
                )
            }
            return FyreChoice(attribute: attribute)
        }
    }
}
