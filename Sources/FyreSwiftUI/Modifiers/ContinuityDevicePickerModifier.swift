import SwiftUI

#if os(tvOS)
import AVKit

/// Lets the user connect an iPhone or iPad as the camera of the Apple TV:
/// `continuityDevicePicker(isPresented: attr(open), onDidConnect: connected)`.
///
/// The element gets a `dismiss` event when the user closes the picker. The other event has the `id` of the device
/// that was connected, and the `name` of its camera.
public enum ContinuityDevicePickerModifier: @unchecked Sendable {
    case continuityDevicePicker(isPresented: NodeAttributeReference<Bool>, onDidConnect: String)
}

extension ContinuityDevicePickerModifier: RuntimeViewModifier {
    public static var baseName: String { "continuityDevicePicker" }
    public static var attributeReferences: [String] { ["isPresented"] }

    public init(syntax: ModifierCall) throws {
        let modifier = "ContinuityDevicePickerModifier"
        try syntax.validateArguments(allowedLabels: ["isPresented", "onDidConnect"], modifier: modifier)
        guard let isPresented = syntax.argument(named: "isPresented").flatMap({
            NodeAttributeReference<Bool>(syntax: $0.expression)
        }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "isPresented")
        }
        let onDidConnect = try syntax.argument(named: "onDidConnect").map {
            try FyreEventName($0, modifier: modifier).rawValue
        } ?? "deviceConnected"
        self = .continuityDevicePicker(isPresented: isPresented, onDidConnect: onDidConnect)
    }

    public func body(content: Content) -> some View {
        switch self {
        case .continuityDevicePicker(let isPresented, let onDidConnect):
            ContinuityDevicePickerBody(isPresented: isPresented, eventName: onDidConnect, content: content)
        }
    }
}

private struct ContinuityDevicePickerBody<Content: View>: View {
    let isPresented: NodeAttributeReference<Bool>
    let eventName: String
    let content: Content

    @Environment(FyreNode.self) private var node: FyreNode?
    @Environment(FyreTabSession.self) private var session: FyreTabSession?
    @Environment(\.fyreContext) private var fyreContext
    @Environment(\.fyreIsFrozenSnapshot) private var isFrozenSnapshot

    private let events = FyreEventSender(isFromUser: false)

    var body: some View {
        let send = events.send
        let frozen = isFrozenSnapshot || fyreContext.isFrozenSnapshot
        if let node = node ?? fyreContext.node, let session = session ?? fyreContext.session {
            let binding = frozen ? .constant(false) : isPresented.presentationBinding(node: node, session: session)
            FyreStylePresentation(isPresented: binding) { binding, _ in
                content.continuityDevicePicker(isPresented: binding) { device in
                    var detail: [String: Any] = [:]
                    detail["id"] = device?.connectionID.uuidString
                    // Read by key: naming `AVCaptureDevice` makes the app link AVFoundation (client-spec 8.4).
                    let cameras = device?.value(forKey: "videoDevices") as? [NSObject]
                    detail["name"] = cameras?.first?.value(forKey: "localizedName") as? String
                    send(eventName, detail)
                }
            }
        } else {
            content
        }
    }
}
#endif
