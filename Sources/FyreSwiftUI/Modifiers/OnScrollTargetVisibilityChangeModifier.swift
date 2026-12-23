import SwiftUI
import FyreBridge

/// Modifier for observing scroll target visibility changes in `ScrollView`s.
@available(iOS 18.0, macOS 15.0, tvOS 18.0, visionOS 2.0, watchOS 11.0, *)
public enum OnScrollTargetVisibilityChangeModifier: @unchecked Sendable {
    case onScrollTargetVisibilityChange(threshold: Double, action: String)
}

@available(iOS 18.0, macOS 15.0, tvOS 18.0, visionOS 2.0, watchOS 11.0, *)
extension OnScrollTargetVisibilityChangeModifier: RuntimeViewModifier {
    public static var baseName: String { "onScrollTargetVisibilityChange" }

    public init(syntax: ModifierCall) throws {
        try syntax.validateArguments(
            allowedLabels: ["threshold", "action"],
            maxUnlabeled: 0,
            modifier: "OnScrollTargetVisibilityChangeModifier"
        )
        let threshold: Double
        if let thresholdArg = syntax.argument(named: "threshold") {
            guard let parsed = Double(finiteSyntax: thresholdArg.expression),
                  parsed >= 0, parsed <= 1 else {
                throw ModifierParseError.invalidArgumentValue(
                    modifier: "OnScrollTargetVisibilityChangeModifier",
                    argument: "threshold",
                    reason: "threshold must be a finite Double in 0...1"
                )
            }
            threshold = parsed
        } else {
            threshold = 0.5
        }

        let action = try syntax.argument(named: "action").map {
            try FyreEventName($0, modifier: "OnScrollTargetVisibilityChangeModifier").rawValue
        } ?? "scrollTargetVisibilityChange"
        self = .onScrollTargetVisibilityChange(threshold: threshold, action: action)
    }

    @ViewBuilder
    public func body(content _content: Content) -> some View {
        switch self {
        case .onScrollTargetVisibilityChange(let threshold, let action):
            OnScrollTargetVisibilityChangeModifierBody(
                threshold: threshold.isFinite ? min(1, max(0, threshold)) : 0.5,
                eventName: action,
                content: _content
            )
        }
    }
}

@available(iOS 18.0, macOS 15.0, tvOS 18.0, visionOS 2.0, watchOS 11.0, *)
private struct OnScrollTargetVisibilityChangeModifierBody<Content: View>: View {
    let threshold: Double
    let eventName: String
    let content: Content

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot
    @State private var report = FyreReport<[String]>()

    private var activeNode: FyreNode? { node ?? fyreContext.node }
    private var frozen: Bool { isFrozenSnapshot || fyreContext.isFrozenSnapshot }

    var body: some View {
        content
            .onScrollTargetVisibilityChange(idType: String.self, threshold: threshold) { visibleIds in
                report.note(visibleIds)
                tell()
            }
            .onReturn(to: activeNode, isFrozen: frozen, perform: tell)
    }

    private func tell() {
        report.tell(activeNode, isFrozen: frozen) { visibleIds in
            guard let activeNode, let activeSession = session ?? fyreContext.session else { return }
            activeSession.dispatchCustomEvent(activeNode.id, name: eventName, detail: ["visibleIds": visibleIds])
        }
    }
}
