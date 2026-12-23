import SwiftUI

#if os(iOS)
import AVKit

/// Tells the page when the user presses a button of the device that takes pictures:
/// `onCameraCaptureEvent(action: shot)`, or `onCameraCaptureEvent(primaryAction: shot, secondaryAction: other)`.
///
/// The event has the `phase`: `began`, `ended` or `cancelled`.
public enum OnCameraCaptureEventModifier: Sendable {
    case onCameraCaptureEvent(isEnabled: Bool, action: String, secondaryAction: String?)
}

extension OnCameraCaptureEventModifier: RuntimeViewModifier {
    public static var baseName: String { "onCameraCaptureEvent" }

    public init(syntax: ModifierCall) throws {
        let modifier = "OnCameraCaptureEventModifier"
        let hasTwoButtons = syntax.argument(named: "primaryAction") != nil
            || syntax.argument(named: "secondaryAction") != nil
        let labels = hasTwoButtons ? ["primaryAction", "secondaryAction"] : ["action"]
        try syntax.validateArguments(allowedLabels: Set(labels + ["isEnabled"]), modifier: modifier)
        let names = try labels.map { label in
            guard let argument = syntax.argument(named: label) else {
                throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: label)
            }
            return try FyreEventName(argument, modifier: modifier).rawValue
        }
        let isEnabled = try syntax.parseDefaultArgument(named: "isEnabled", default: true, modifier: modifier)
        self = .onCameraCaptureEvent(
            isEnabled: isEnabled, action: names[0], secondaryAction: hasTwoButtons ? names[1] : nil
        )
    }

    public func body(content: Content) -> some View {
        switch self {
        case .onCameraCaptureEvent(let isEnabled, let action, let secondaryAction):
            OnCameraCaptureEventBody(
                isEnabled: isEnabled, eventName: action, secondaryName: secondaryAction, content: content
            )
        }
    }
}

private struct OnCameraCaptureEventBody<Content: View>: View {
    let isEnabled: Bool
    let eventName: String
    let secondaryName: String?
    let content: Content

    private let events = FyreEventSender(isFromUser: true)

    var body: some View {
        let send = events.send
        if let secondaryName {
            content.onCameraCaptureEvent(
                isEnabled: isEnabled, primaryAction: report(eventName, with: send),
                secondaryAction: report(secondaryName, with: send)
            )
        } else {
            content.onCameraCaptureEvent(isEnabled: isEnabled, action: report(eventName, with: send))
        }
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
