import Dispatch
import Foundation
import Synchronization
import FyreBridge
#if os(iOS) || os(tvOS) || os(visionOS)
import UIKit
#endif

/// Observes Apple OS memory-pressure signals and forwards them to ``FyreEngine/handleMemoryPressure(_:)``.
///
/// Uses `DispatchSource.makeMemoryPressureSource`, and on iOS/tvOS/visionOS also
/// `UIApplication.didReceiveMemoryWarningNotification`, releasing all observers on `stop()`/`deinit`.
@MainActor
package final class FyreMemoryPressureMonitor {
    /// Whether the engines of this process hear that the system is short of memory. The tests turn this off. Otherwise the pages that nobody sees
    /// would go in the middle of a test, because something else on this computer needs a lot of memory.
    package static var listensToSystem = true

    private struct Storage: @unchecked Sendable {
        var notificationObserver: (any NSObjectProtocol)?
        var dispatchSource: (any DispatchSourceMemoryPressure)?
    }

    private let storage = Mutex(Storage())

    init() {}

    deinit {
        let (observer, source) = storage.withLock { state -> ((any NSObjectProtocol)?, (any DispatchSourceMemoryPressure)?) in
            let pair = (state.notificationObserver, state.dispatchSource)
            state.notificationObserver = nil
            state.dispatchSource = nil
            return pair
        }
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
        source?.cancel()
    }

    var isListening: Bool { storage.withLock { $0.dispatchSource != nil } }

    func start(handler: @escaping @MainActor (FyreMemoryPressureLevel) -> Void) {
        stop()
        guard Self.listensToSystem else { return }

        #if os(iOS) || os(tvOS) || os(visionOS)
        let observer: (any NSObjectProtocol)? = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { _ in
            // If memory is critical, the source below says so.
            Task { @MainActor in
                handler(.warning)
            }
        }
        #else
        let observer: (any NSObjectProtocol)? = nil
        #endif

        let source = DispatchSource.makeMemoryPressureSource(
            eventMask: [.warning, .critical],
            queue: .main
        )
        source.setEventHandler { [weak source] in
            guard let source else { return }
            let event = source.data
            let level: FyreMemoryPressureLevel = event.contains(.critical) ? .critical : .warning
            Task { @MainActor in
                handler(level)
            }
        }
        source.resume()

        storage.withLock { state in
            state.notificationObserver = observer
            state.dispatchSource = source
        }
    }

    func stop() {
        let (observer, source) = storage.withLock { state -> ((any NSObjectProtocol)?, (any DispatchSourceMemoryPressure)?) in
            let pair = (state.notificationObserver, state.dispatchSource)
            state.notificationObserver = nil
            state.dispatchSource = nil
            return pair
        }
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
        source?.cancel()
    }
}
