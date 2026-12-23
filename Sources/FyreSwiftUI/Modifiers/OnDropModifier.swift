import SwiftUI
import UniformTypeIdentifiers

/// Gives the page the files and texts that people drop on an element.
#if os(iOS) || os(macOS) || os(visionOS)
public enum OnDropModifier: @unchecked Sendable {
    case onDrop(of: [UTType], isTargeted: String?, perform: String)
}

extension OnDropModifier: RuntimeViewModifier {
    public static var baseName: String { "onDrop" }
    public static var attributeReferences: [String] { ["isTargeted"] }

    public init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: ["of", "isTargeted", "perform"],
            maxUnlabeled: 0,
            modifier: "OnDropModifier"
        )

        guard let ofArg = syntax.argument(named: "of") else {
            throw ModifierParseError.missingRequiredArgument(modifier: "OnDropModifier", argument: "of")
        }
        let supportedTypes = try Self.parseContentTypes(from: ofArg.expression)

        let isTargeted: String?
        if let targetArg = syntax.argument(named: "isTargeted") {
            if targetArg.expression.isNil {
                isTargeted = nil
            } else if case .attr(let attrName, _, _) = targetArg.expression {
                let name = ModifierArgument(label: "isTargeted", expression: .identifier(attrName))
                isTargeted = try FyreEventName(name, modifier: "OnDropModifier").rawValue
            } else {
                isTargeted = try FyreEventName(targetArg, modifier: "OnDropModifier").rawValue
            }
        } else {
            isTargeted = nil
        }

        let perform = try syntax.argument(named: "perform").map {
            try FyreEventName($0, modifier: "OnDropModifier").rawValue
        } ?? "itemDrop"

        self = .onDrop(of: supportedTypes, isTargeted: isTargeted, perform: perform)
    }

    private static func parseContentTypes(from expr: ModifierExpr) throws -> [UTType] {
        guard case .array(let elements) = expr else {
            throw ModifierParseError.invalidArgumentValue(
                modifier: "OnDropModifier",
                argument: "of",
                reason: "expected an array of UTType or UTI identifier strings"
            )
        }
        var result: [UTType] = []
        result.reserveCapacity(elements.count)
        for element in elements {
            if let utType = UTType(syntax: element) {
                result.append(utType)
            } else if let member = element.memberName(allowingBase: "UTType"),
                      let fallback = Self.additionalUTType(named: member) {
                result.append(fallback)
            } else if let identifier = String(syntax: element) {
                guard !identifier.isEmpty, let utType = UTType(identifier) else {
                    throw ModifierParseError.invalidArgumentValue(
                        modifier: "OnDropModifier",
                        argument: "of",
                        reason: "unknown UTI identifier '\(identifier)'"
                    )
                }
                result.append(utType)
            } else {
                throw ModifierParseError.invalidArgumentValue(
                    modifier: "OnDropModifier",
                    argument: "of",
                    reason: "could not parse '\(element.boundedDescription())' as UTType or UTI string"
                )
            }
        }
        return result
    }

    private static func additionalUTType(named name: String) -> UTType? {
        switch name {
        case "url": return .url
        case "fileURL": return .fileURL
        case "utf8PlainText": return .utf8PlainText
        case "utf16PlainText": return .utf16PlainText
        case "commaSeparatedText": return .commaSeparatedText
        case "tabSeparatedText": return .tabSeparatedText
        case "utf8TabSeparatedText": return .utf8TabSeparatedText
        default: return nil
        }
    }

    @ViewBuilder
    public func body(content _content: Content) -> some View {
        switch self {
        case .onDrop(let supportedTypes, let isTargeted, let perform):
            FyreDropTarget(content: _content, types: supportedTypes, event: perform, isTargetedEvent: isTargeted)
        }
    }
}
#endif
