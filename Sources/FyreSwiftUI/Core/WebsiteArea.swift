import QuartzCore
import SwiftUI

#if os(iOS) || os(macOS) || os(visionOS)
/// The websites on a page: web views, also in a view of the app. What the user types or points at there is nothing for the page, as with an
/// `<iframe>` in a browser. It could be a password (client-spec 8.2).
@MainActor
enum WebsiteArea {
    #if os(macOS)
    typealias Responder = NSResponder
    typealias PlatformView = NSView
    #else
    typealias Responder = UIResponder
    typealias PlatformView = UIView
    #endif

    /// Whether this is a web view, or something in one. The client does not link WebKit, so there may be no such class.
    static func contains(_ responder: Responder?) -> Bool {
        guard let webView = NSClassFromString("WKWebView"), let view = responder as? PlatformView else { return false }
        return sequence(first: view, next: \.superview).contains { $0.isKind(of: webView) }
    }

    /// Whether the user types there now.
    static var hasKeyboard: Bool {
        #if os(macOS)
        // A sheet of the page has a window of its own.
        NSApplication.shared.windows.contains { $0.isKeyWindow && contains($0.firstResponder) }
        #else
        contains(KeyboardFocus.responder)
        #endif
    }

    /// Whether there is one at this place, in SwiftUI's global coordinates, and nothing in front of it.
    static func isInFront(at place: CGPoint, in session: FyreTabSession?) -> Bool {
        guard let window = session?.window else { return false }
        #if os(macOS)
        return contains(window.contentView?.hitTest(NSPoint(x: place.x, y: window.frame.height - place.y)))
        #else
        return contains(window.hitTest(place, with: nil))
        #endif
    }
}
#endif

#if os(iOS) || os(visionOS)
/// A touch in a website. SwiftUI also tells the gestures around a web view of it.
@MainActor
struct WebsiteTouch {
    private weak var touch: UITouch?
    /// The clock of the touches. For the one in `ProcessInfo`, each app would have to tell Apple a reason.
    private let start = CACurrentMediaTime()

    init?(_ touch: UITouch) {
        guard WebsiteArea.contains(touch.view) else { return nil }
        self.touch = touch
    }

    /// Whether what SwiftUI tells now can come from this touch. A tap can wait for a second one first. After that, a gesture has another cause, such
    /// as VoiceOver, which does not touch.
    var isRecent: Bool {
        let now = CACurrentMediaTime()
        guard let touch else { return now - start < 1.5 }
        return ![.ended, .cancelled].contains(touch.phase) || now - touch.timestamp < 1
    }
}
#endif

extension FyreTabSession {
    /// Whether the page can hear of a gesture now. It cannot while the user touches a website on it.
    var hearsGestures: Bool {
        #if os(iOS) || os(visionOS)
        keyboard.websiteTouch?.isRecent != true
        #else
        true
        #endif
    }

    /// Whether the page can hear of a key now. It cannot while the user types into a website on it.
    var hearsKeys: Bool {
        #if os(iOS) || os(macOS) || os(visionOS)
        !WebsiteArea.hasKeyboard
        #else
        true
        #endif
    }
}
