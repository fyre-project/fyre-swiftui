import Darwin

/// Measures how much of the main thread's stack is used from now on.
///
/// It fills the part that nobody uses yet with a pattern, and later looks how much of that is gone.
@MainActor
public struct StackUse {
    private static let pattern: UInt64 = 0xA5A5_5A5A_DEAD_BEEF
    private static let measuredBytes = 4 << 20

    private let top = UInt(bitPattern: pthread_get_stackaddr_np(pthread_self()))
    private let bottom: UInt

    public init() {
        let size = min(UInt(pthread_get_stacksize_np(pthread_self())) - 65_536, UInt(Self.measuredBytes))
        bottom = (top - size) & ~7
        fill()
    }

    @inline(never)
    private func fill() {
        var local = 0
        let here = withUnsafePointer(to: &local) { UInt(bitPattern: $0) }
        // What is this close is for the calls of this function itself.
        var address = (here - 16_384) & ~7
        while address >= bottom {
            UnsafeMutablePointer<UInt64>(bitPattern: address)?.pointee = Self.pattern
            address -= 8
        }
    }

    /// The most bytes that the main thread has used at one time.
    public var bytes: Int {
        var address = bottom
        while address < top, UnsafePointer<UInt64>(bitPattern: address)?.pointee == Self.pattern { address += 8 }
        return Int(top - address)
    }
}
