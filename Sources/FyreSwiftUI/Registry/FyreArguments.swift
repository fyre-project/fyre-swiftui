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
    private let call: ModifierCall
    /// The element that has the style, if it is no view.
    private let element: FyreNode?
    private var knownLabels: Set<String> = []
    private var knownPositions = 0

    init(_ call: ModifierCall, of element: FyreNode? = nil) {
        self.call = call
        self.element = element
    }

    // MARK: - Values of Swift and SwiftUI

    /// The argument with this label.
    public func value<Value: FyreStyleValue>(_ label: String, as type: Value.Type = Value.self) throws -> Value {
        try required(label, valueIfPresent(label))
    }

    /// The argument with this label, or `nil` if there is none.
    public func valueIfPresent<Value: FyreStyleValue>(_ label: String, as type: Value.Type = Value.self) throws -> Value? {
        try read(label, convert)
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

    // MARK: - Reading

    /// Throws an error if the style has an argument that nobody has read.
    func checkAllRead() throws {
        try call.validateArguments(allowedLabels: knownLabels, maxUnlabeled: knownPositions, modifier: call.name)
    }

    /// How an error calls an argument without a label.
    private func name(of position: Int) -> String { "\(position + 1)" }

    private func required<Value>(_ name: String, _ value: Value?) throws -> Value {
        guard let value else { throw ModifierParseError.missingRequiredArgument(modifier: call.name, argument: name) }
        return value
    }

    private func read<Value>(_ label: String, _ convert: (ModifierArgument) throws -> Value?) throws -> Value? {
        knownLabels.insert(label)
        return try read(call.argument(named: label), called: label, convert)
    }

    private func read<Value>(at position: Int, _ convert: (ModifierArgument) throws -> Value?) throws -> Value? {
        knownPositions = max(knownPositions, position + 1)
        return try read(call.unlabeledArgument(at: position), called: name(of: position), convert)
    }

    private func read<Value>(
        _ argument: ModifierArgument?, called name: String, _ convert: (ModifierArgument) throws -> Value?
    ) throws -> Value? {
        guard let argument, !argument.expression.isNil else { return nil }
        if let value = try convert(argument) { return value }
        throw ModifierParseError.invalidArgumentValue(
            modifier: call.name,
            argument: name,
            reason: "could not parse '\(argument.expression.boundedDescription())' as \(Value.self)"
        )
    }

    private nonisolated func convert<Value: FyreStyleValue>(_ argument: ModifierArgument) throws -> Value? {
        // It says why it refuses a name.
        if Value.self == FyreEventName.self { return try FyreEventName(argument, modifier: call.name) as? Value }
        if Value.self == FyreTemplate.self { return FyreTemplate(syntax: argument.expression, element: element) as? Value }
        return (Value.self as? any SyntaxConvertible.Type)?.init(syntax: argument.expression) as? Value
    }

    private nonisolated func convertCase<Value: RawRepresentable<String>>(_ argument: ModifierArgument) -> Value? {
        argument.expression.memberName(allowingBase: "\(Value.self)").flatMap(Value.init(rawValue:))
    }
}
