import Foundation
import FyreBridge
#if canImport(UserNotifications)
import UserNotifications
#endif

/// Injectable transport adapter for ``FyreNotificationProvider`` so unit tests can verify
/// authorization and scheduling without requiring a signed `.app` bundle.
public protocol FyreNotificationCenterClient: Sendable {
    /// What the user has decided so far.
    func permission() async -> FyreNotificationPermission
    /// Asks the user, unless they have decided already.
    func requestAuthorization() async throws
    func scheduleNotification(identifier: String, title: String, body: String) async throws
}

/// Opt-in `UserNotifications` provider implementing ``FyreNotificationCapability`` for the
/// Web Notification API (`Notification.requestPermission()` and `new Notification(...)`).
///
/// Packaged as a separate SwiftPM library (`FyreNotifications`) so apps that do not post
/// notifications never link `UserNotifications`. It works neither on Apple TV, which shows no notifications,
/// nor in a program without an app bundle.
public final class FyreNotificationProvider: FyreNotificationCapability, Sendable {
    public let capabilityID: String
    public var isAvailable: Bool { client != nil }
    private let client: (any FyreNotificationCenterClient)?

    public init(
        capabilityID: String = FyreCapabilityID.notifications,
        client: (any FyreNotificationCenterClient)? = nil
    ) {
        self.capabilityID = capabilityID
        #if canImport(UserNotifications) && !os(tvOS)
        self.client = client ?? SystemNotificationCenterClient()
        #else
        self.client = client
        #endif
    }

    public func requestPermission() async throws -> FyreNotificationPermission {
        let client = try availableClient()
        // On a Mac, this throws if the user has refused. The permission says so, too.
        try? await client.requestAuthorization()
        return await client.permission()
    }

    public func post(id: String, title: String, body: String) async throws {
        let client = try availableClient()
        guard await client.permission() == .granted else {
            throw FyreCallError(.notAllowed, "The user has not allowed notifications.")
        }
        try await client.scheduleNotification(identifier: "dev.fyre.notification.\(id)", title: title, body: body)
    }

    private func availableClient() throws -> any FyreNotificationCenterClient {
        guard let client else { throw FyreCallError(.notReadable, "There are no notifications here.") }
        return client
    }
}

#if canImport(UserNotifications) && !os(tvOS)
private struct SystemNotificationCenterClient: FyreNotificationCenterClient {
    /// `UNUserNotificationCenter.current()` asserts in unbundled macOS CLI tools (such as `swift test`),
    /// so only a real `.app` or `.appex` bundle gets a client.
    init?() {
        let ext = Bundle.main.bundleURL.pathExtension.lowercased()
        guard Bundle.main.bundleIdentifier != nil, ext == "app" || ext == "appex" else { return nil }
    }

    func permission() async -> FyreNotificationPermission {
        switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
        case .notDetermined: .undetermined
        case .denied: .denied
        default: .granted
        }
    }

    func requestAuthorization() async throws {
        _ = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
    }

    func scheduleNotification(identifier: String, title: String, body: String) async throws {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        try await UNUserNotificationCenter.current().add(request)
    }
}
#endif
