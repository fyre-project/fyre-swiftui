import SwiftUI

/// Makes the headers of the sections inside stand out more, with `.increased`, or as usual, with `.standard`.
///
/// ```vml
/// <List>
///     <Section style="headerProminence(.increased)">
///         <Text template="header">Today</Text>
///         <Text>Water the plants</Text>
///     </Section>
/// </List>
/// ```
enum HeaderProminenceModifier: @unchecked Sendable {
    case headerProminence(Prominence)
}

extension HeaderProminenceModifier: RuntimeViewModifier {
    static var baseName: String { "headerProminence" }

    init(syntax: ModifierCall) throws {
        try syntax.validateArguments(allowedLabels: [], maxUnlabeled: 1, modifier: "HeaderProminenceModifier")
        guard let prominence = syntax.unlabeledArgument(at: 0).flatMap({ Prominence(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: "HeaderProminenceModifier", argument: "prominence")
        }
        self = .headerProminence(prominence)
    }

    @ViewBuilder
    func body(content _content: Content) -> some View {
        switch self {
        case .headerProminence(let prominence):
            _content.headerProminence(prominence)
        }
    }
}
