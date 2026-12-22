import Foundation
import FyreBridge
#if canImport(UserNotifications)
import UserNotifications
#endif
#if os(macOS)
import AppKit
#elseif os(watchOS)
import WatchKit
#else
import UIKit
#endif

/// Injectable transport adapter for ``FyreNotificationProvider`` so unit tests can verify
/// authorization and scheduling without requiring a signed `.app` bundle.
public protocol FyreNotificationCenterClient: Sendable {
    /// What the user has decided so far.
    func permission() async -> FyreNotificationPermission
    /// Asks the user, unless they have decided already.
    func requestAuthorization() async throws
    /// Returns whether the user gets to see it.
    func scheduleNotification(identifier: String, title: String, body: String) async throws -> Bool
}

/// Opt-in `UserNotifications` provider implementing ``FyreNotificationCapability`` for the
/// Web Notification API (`Notification.requestPermission()` and `new Notification(...)`).
///
/// Packaged as a separate SwiftPM library (`FyreNotifications`) so apps that do not post
/// notifications never link `UserNotifications`. It works neither on Apple TV, which shows no notifications,
/// nor in a program without an app bundle.
///
/// While the app is in front, the system only shows a notification if a delegate wants it. The provider sets one if the
/// app has none. A `UNUserNotificationCenterDelegate` of your own has to return `[.banner, .list, .sound]` from
/// `userNotificationCenter(_:willPresent:)`, for each identifier that starts with `dev.fyre.notification.`.
public final class FyreNotificationProvider: FyreNotificationCapability, Sendable {
    public let capabilityID: String
    public var isAvailable: Bool { client != nil }
    private let client: (any FyreNotificationCenterClient)?
    static let identifierPrefix = "dev.fyre.notification."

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

    public func post(id: String, title: String, body: String) async throws -> Bool {
        let client = try availableClient()
        guard await client.permission() == .granted else {
            throw FyreCallError(.notAllowed, "The user has not allowed notifications.")
        }
        return try await client.scheduleNotification(identifier: Self.identifierPrefix + id, title: title, body: body)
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

    func scheduleNotification(identifier: String, title: String, body: String) async throws -> Bool {
        let canShow = await FyreNotificationPresenter.canShow(in: UNUserNotificationCenter.current()) {
            #if os(macOS)
            NSApplication.shared.isActive
            #elseif os(watchOS)
            WKApplication.shared().applicationState != .background
            #else
            UIApplication.shared.applicationState != .background
            #endif
        }
        guard canShow else { return false }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        try await UNUserNotificationCenter.current().add(request)
        return true
    }
}

/// Shows what a page posts while the app is in front. Never replaces a delegate of the app.
final class FyreNotificationPresenter: NSObject, UNUserNotificationCenterDelegate, Sendable {
    /// The notification center does not keep its delegate.
    static let shared = FyreNotificationPresenter()

    /// Whether the user can see a notification now. A delegate of the app may still decide against it.
    @MainActor
    static func canShow(in center: any FyreNotificationDelegateHolder, isInFront: @MainActor () -> Bool) -> Bool {
        if center.delegate == nil { center.delegate = shared }
        let method = #selector(UNUserNotificationCenterDelegate.userNotificationCenter(_:willPresent:withCompletionHandler:))
        return center.delegate?.responds(to: method) == true || !isInFront()
    }

    /// Everything else stays as it is without a delegate.
    static func options(for identifier: String) -> UNNotificationPresentationOptions {
        identifier.hasPrefix(FyreNotificationProvider.identifierPrefix) ? [.banner, .list, .sound] : []
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler(Self.options(for: notification.request.identifier))
    }
}

protocol FyreNotificationDelegateHolder: AnyObject {
    var delegate: (any UNUserNotificationCenterDelegate)? { get set }
}

extension UNUserNotificationCenter: FyreNotificationDelegateHolder {}
#endif
