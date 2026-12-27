import SwiftUI

/// The arguments that a style gives to a modifier of the app.
///
/// For `card("New", tone: .calm)`, the modifier reads `value(at: 0)` and `value("tone")`. If the style has something else there,
/// this throws an error. The modifier is then left out, and the author of the page reads why, as with a modifier of SwiftUI. The same
/// happens to an argument that the modifier does not read. So read every argument that the modifier knows, also one that it does not
/// need this time.
///
/// Where the style has `attr(title)`, the modifier gets what the attribute holds. When the attribute changes, the modifier is made anew.
@MainActor
public final class FyreArguments {
    private enum Source {
        case call(ModifierCall)
        /// The attributes of an element. A package writes them like the arguments of its initializer in Swift.
        case attributes(FyreNode)
    }

    private let source: Source
    /// What the page writes in front of the arguments.
    let name: String
    /// The element that has the style, if it is no view.
    private let element: FyreNode?
    private var knownLabels: Set<String> = []
    private var knownPositions = 0
    /// The arguments of each call that the modifier has read.
    private var calls: [FyreArguments] = []
    /// The calls that it has looked for and not found, by the name of the argument.
    private var missingCalls: [String: [String]] = [:]

    init(_ call: ModifierCall, of element: FyreNode? = nil) {
        source = .call(call)
        name = call.name
        self.element = element
    }

    package init(attributesOf element: FyreNode) {
        source = .attributes(element)
        name = element.tagName
        self.element = element
    }

    private func argument(_ label: String) -> ModifierArgument? {
        switch source {
        case .call(let call): call.argument(named: label)
        case .attributes(let element): element.expression(for: label).map { ModifierArgument(label: label, expression: $0) }
        }
    }

    /// An attribute always has a name.
    private func argument(at position: Int) -> ModifierArgument? {
        if case .call(let call) = source { call.unlabeledArgument(at: position) } else { nil }
    }

    // MARK: - Values of Swift and SwiftUI

    /// The argument with this label.
    public func value<Value: FyreStyleValue>(_ label: String, as type: Value.Type = Value.self) throws -> Value {
        try required(label, valueIfPresent(label))
    }

    /// The argument with this label, or `nil` if there is none.
    public func valueIfPresent<Value: FyreStyleValue>(_ label: String, as type: Value.Type = Value.self) throws -> Value? {
        if case .attributes(let element) = source, let text = element.attributeValue(for: label) {
            // As in every other attribute, a text has no quotes, and a name alone means true.
            if Value.self == String.self {
                knownLabels.insert(label)
                return text as? Value
            }
            if Value.self == Bool.self, let value = FyreNode.parseBool(text, for: label, isPresence: true) {
                knownLabels.insert(label)
                return value as? Value
            }
        }
        return try read(label, convert)
    }

    /// The argument at this position, which has no label.
    public func value<Value: FyreStyleValue>(at position: Int, as type: Value.Type = Value.self) throws -> Value {
        try required(name(of: position), valueIfPresent(at: position))
    }

    /// The argument at this position, which has no label, or `nil` if there is none.
    public func valueIfPresent<Value: FyreStyleValue>(at position: Int, as type: Value.Type = Value.self) throws -> Value? {
        try read(at: position, convert)
    }

    // MARK: - Values of the App

    /// The argument with this label, as an enum of the app. For `.calm`, it needs a case whose raw value is `"calm"`.
    public func value<Value: RawRepresentable<String>>(_ label: String, as type: Value.Type = Value.self) throws -> Value {
        try required(label, valueIfPresent(label))
    }

    /// The argument with this label, as an enum of the app, or `nil` if there is none.
    public func valueIfPresent<Value: RawRepresentable<String>>(
        _ label: String, as type: Value.Type = Value.self
    ) throws -> Value? {
        try read(label, convertCase)
    }

    /// The argument at this position, which has no label, as an enum of the app.
    public func value<Value: RawRepresentable<String>>(at position: Int, as type: Value.Type = Value.self) throws -> Value {
        try required(name(of: position), valueIfPresent(at: position))
    }

    /// The argument at this position, which has no label, as an enum of the app, or `nil` if there is none.
    public func valueIfPresent<Value: RawRepresentable<String>>(
        at position: Int, as type: Value.Type = Value.self
    ) throws -> Value? {
        try read(at: position, convertCase)
    }

    // MARK: - Calls

    /// The arguments of a call that stands in the place of a value. For `foregroundStyle(by: .value("City", "Berlin"))`, the modifier reads:
    ///
    /// ```swift
    /// if let city = arguments.callIfPresent("by", named: "value") {
    ///     let value = PlottableValue.value(try city.value(at: 0, as: String.self), try city.value(at: 1, as: String.self))
    ///     return { (mark: AnyChartContent) in AnyChartContent(mark.foregroundStyle(by: value)) }
    /// }
    /// ```
    ///
    /// This is `nil` if there is no argument with this label, or something else than this call. Then the modifier can look for another call or a
    /// value there. If it finds none, the author of the page reads that. A name alone, such as `.standard`, is a call without arguments.
    public func callIfPresent(_ label: String, named name: String) -> FyreArguments? {
        arguments(of: name, in: argument(label), called: label) { knownLabels.insert(label) }
    }

    /// The arguments of a call at this position, which has no label, as in `interpolationMethod(.catmullRom(alpha: 0.5))`.
    public func callIfPresent(at position: Int, named name: String) -> FyreArguments? {
        arguments(of: name, in: argument(at: position), called: self.name(of: position)) {
            knownPositions = max(knownPositions, position + 1)
        }
    }

    private func arguments(
        of name: String, in argument: ModifierArgument?, called label: String, noteRead: () -> Void
    ) -> FyreArguments? {
        guard let argument else { return nil }
        var found: ModifierCall?
        switch argument.expression {
        case .call(let call) where call.name == name: found = call
        case .member(_, name): found = ModifierCall(callee: argument.expression)
        case .nil: break
        default:
            missingCalls[label, default: []].append(name)
            return nil
        }
        noteRead()
        guard let found else { return nil }
        let arguments = FyreArguments(found, of: element)
        calls.append(arguments)
        return arguments
    }

    // MARK: - Reading

    /// What `make` returns. Throws an error if something is wrong with an argument, or if the style has one that nobody has read.
    func read<Result>(by make: (FyreArguments) throws -> Result) throws -> Result {
        do {
            let result = try make(self)
            try checkAllRead()
            return result
        } catch {
            // The modifier has looked for a call there. That says more than what else it has missed after that.
            throw wrongCall ?? error
        }
    }

    /// What is wrong with an argument that nobody has read, because it is not the call that the modifier has looked for.
    private var wrongCall: ModifierParseError? {
        let arguments = switch source {
        case .call(let call): call.arguments
        case .attributes: missingCalls.keys.sorted().compactMap(argument)
        }
        for (position, argument) in arguments.enumerated() {
            let label = argument.label ?? name(of: position), isRead = argument.label.map(knownLabels.contains) ?? (position < knownPositions)
            guard !isRead, let names = missingCalls[label] else { continue }
            return invalid(argument, called: label, expected: names.map { ".\($0)(…)" }.joined(separator: " or "))
        }
        return nil
    }

    private func checkAllRead() throws {
        if let wrongCall { throw wrongCall }
        // An element also has attributes that are no arguments, such as its id.
        if case .call(let call) = source {
            try call.validateArguments(allowedLabels: knownLabels, maxUnlabeled: knownPositions, modifier: name)
        }
        for call in calls { try call.checkAllRead() }
    }

    /// How an error calls an argument without a label.
    func name(of position: Int) -> String { "\(position + 1)" }

    func required<Value>(_ argument: String, _ value: Value?) throws -> Value {
        guard let value else { throw ModifierParseError.missingRequiredArgument(modifier: name, argument: argument) }
        return value
    }

    func read<Value>(_ label: String, _ convert: (ModifierArgument) throws -> Value?) throws -> Value? {
        knownLabels.insert(label)
        return try read(argument(label), called: label, convert)
    }

    func read<Value>(at position: Int, _ convert: (ModifierArgument) throws -> Value?) throws -> Value? {
        knownPositions = max(knownPositions, position + 1)
        return try read(argument(at: position), called: name(of: position), convert)
    }

    private func read<Value>(
        _ argument: ModifierArgument?, called name: String, _ convert: (ModifierArgument) throws -> Value?
    ) throws -> Value? {
        guard let argument, !argument.expression.isNil else { return nil }
        if let value = try convert(argument) { return value }
        throw invalid(argument, called: name, expected: "\(Value.self)")
    }

    private func invalid(_ argument: ModifierArgument, called label: String, expected: String) -> ModifierParseError {
        .invalidArgumentValue(
            modifier: name, argument: label, reason: "could not parse '\(argument.expression.boundedDescription())' as \(expected)"
        )
    }

    private nonisolated func convert<Value: FyreStyleValue>(_ argument: ModifierArgument) throws -> Value? {
        // It says why it refuses a name.
        if Value.self == FyreEventName.self { return try FyreEventName(argument, modifier: name) as? Value }
        if Value.self == FyreTemplate.self { return FyreTemplate(syntax: argument.expression, element: element) as? Value }
        return (Value.self as? any SyntaxConvertible.Type)?.init(syntax: argument.expression) as? Value
    }

    private nonisolated func convertCase<Value: RawRepresentable<String>>(_ argument: ModifierArgument) -> Value? {
        argument.expression.memberName(allowingBase: "\(Value.self)").flatMap(Value.init(rawValue:))
    }
}
