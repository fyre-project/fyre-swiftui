import SwiftUI

/// Says how a list looks. Every system has `.automatic` and `.plain`. An iPhone, iPad and Apple Vision Pro also have `.inset`, `.insetGrouped`,
/// `.grouped` and `.sidebar`, a Mac `.inset`, `.sidebar` and `.bordered`, an Apple TV `.grouped`, and an Apple Watch `.carousel` and `.elliptical`.
///
/// ```vml
/// <List style="listStyle(.plain)">
///     <Text>Milk</Text>
///     <Text>Bread</Text>
/// </List>
/// ```
enum ListStyleModifier: @unchecked Sendable {
    case listStyle(AnyListStyle)
}

extension ListStyleModifier: RuntimeViewModifier {
    static var baseName: String { "listStyle" }

    init(syntax: ModifierCall) throws {
        var errors: [Error] = []
        do {
            try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: "ListStyleModifier")
            guard let value0 = syntax.unlabeledArgument(at: 0).flatMap({ AnyListStyle(syntax: $0.expression) }) else {
                throw ModifierParseError.missingRequiredArgument(modifier: "ListStyleModifier", argument: "style")
            }
            self = .listStyle(value0)
            return
        } catch {
            errors.append(error)
        }
        throw ModifierParseError.noMatchingVariant(modifier: "ListStyleModifier", errors: errors)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .listStyle(let value0):
            switch value0 {
            case .automatic:
                _content.listStyle(.automatic)
            case .plain:
                _content.listStyle(.plain)
            #if os(iOS) || os(macOS) || os(visionOS)
            case .inset:
                _content.listStyle(.inset)
            case .sidebar:
                _content.listStyle(.sidebar)
            #endif
            #if os(iOS) || os(tvOS) || os(visionOS)
            case .grouped:
                _content.listStyle(.grouped)
            #endif
            #if os(iOS) || os(visionOS)
            case .insetGrouped:
                _content.listStyle(.insetGrouped)
            #endif
            #if os(macOS)
            case .bordered:
                _content.listStyle(.bordered)
            #endif
            #if os(watchOS)
            case .carousel:
                _content.listStyle(.carousel)
            case .elliptical:
                _content.listStyle(.elliptical)
            #endif
            }
        }
    }
}
