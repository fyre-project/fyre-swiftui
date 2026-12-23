import SwiftUI

#if os(iOS)
import AVKit

/// Tells the page when the user presses a button of the device that takes pictures:
/// `onCameraCaptureEvent(action: shot)`, or `onCameraCaptureEvent(primaryAction: shot, secondaryAction: other)`.
///
/// The event has the `phase`: `began`, `ended` or `cancelled`. With `defaultSoundDisabled: true`, the system does not
/// play its sound, from iOS 26 on.
public enum OnCameraCaptureEventModifier: Sendable {
    case onCameraCaptureEvent(isEnabled: Bool, defaultSoundDisabled: Bool, action: String, secondaryAction: String?)
}

extension OnCameraCaptureEventModifier: RuntimeViewModifier {
    public static var baseName: String { "onCameraCaptureEvent" }

    public init(syntax: ModifierCall) throws {
        let modifier = "OnCameraCaptureEventModifier"
        let hasTwoButtons = syntax.argument(named: "primaryAction") != nil
            || syntax.argument(named: "secondaryAction") != nil
        let labels = hasTwoButtons ? ["primaryAction", "secondaryAction"] : ["action"]
        try syntax.validateArguments(
            allowedLabels: Set(labels + ["isEnabled", "defaultSoundDisabled"]), modifier: modifier
        )
        let names = try labels.map { label in
            guard let argument = syntax.argument(named: label) else {
                throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: label)
            }
            return try FyreEventName(argument, modifier: modifier).rawValue
        }
        self = .onCameraCaptureEvent(
            isEnabled: try syntax.parseDefaultArgument(named: "isEnabled", default: true, modifier: modifier),
            defaultSoundDisabled: try syntax.parseDefaultArgument(
                named: "defaultSoundDisabled", default: false, modifier: modifier
            ),
            action: names[0],
            secondaryAction: hasTwoButtons ? names[1] : nil
        )
    }

    public func body(content: Content) -> some View {
        switch self {
        case .onCameraCaptureEvent(let isEnabled, let defaultSoundDisabled, let action, let secondaryAction):
            OnCameraCaptureEventBody(
                isEnabled: isEnabled, defaultSoundDisabled: defaultSoundDisabled,
                eventName: action, secondaryName: secondaryAction, content: content
            )
        }
    }
}

private struct OnCameraCaptureEventBody<Content: View>: View {
    let isEnabled: Bool
    let defaultSoundDisabled: Bool
    let eventName: String
    let secondaryName: String?
    let content: Content

    private let events = FyreEventSender(isFromUser: true)

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext

    var body: some View {
        let action = report(eventName, with: events.send)
        let secondaryAction = secondaryName.map { report($0, with: events.send) }
        if #available(iOS 26.0, *) {
            if let secondaryAction {
                content.onCameraCaptureEvent(
                    isEnabled: isEnabled, defaultSoundDisabled: defaultSoundDisabled,
                    primaryAction: action, secondaryAction: secondaryAction
                )
            } else {
                content.onCameraCaptureEvent(
                    isEnabled: isEnabled, defaultSoundDisabled: defaultSoundDisabled, action: action
                )
            }
        } else {
            SwiftUI.Group {
                if let secondaryAction {
                    content.onCameraCaptureEvent(
                        isEnabled: isEnabled, primaryAction: action, secondaryAction: secondaryAction
                    )
                } else {
                    content.onCameraCaptureEvent(isEnabled: isEnabled, action: action)
                }
            }
            .onAppear {
                if defaultSoundDisabled { warnAboutSound() }
            }
        }
    }

    private func warnAboutSound() {
        FyreDiagnostics.emit(
            severity: .warning,
            category: .modifier,
            code: "FYRE-MOD-002",
            message: "onCameraCaptureEvent: 'defaultSoundDisabled' has no effect before iOS 26.",
            hint: "The system plays its sound there, so play none of your own.",
            node: node ?? fyreContext.node,
            session: session ?? fyreContext.session,
            dedupeKey: "camera-sound",
            deferSessionRecord: true
        )
    }

    private func report(
        _ name: String, with send: @escaping @MainActor (String, [String: Any]) -> Void
    ) -> (AVCaptureEvent) -> Void {
        { event in
            let phase = switch event.phase {
            case .began: "began"
            case .ended: "ended"
            case .cancelled: "cancelled"
            @unknown default: "unknown"
            }
            send(name, ["phase": phase])
        }
    }
}
#endif
