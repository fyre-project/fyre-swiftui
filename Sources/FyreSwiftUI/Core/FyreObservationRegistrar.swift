import Observation

/// Tells SwiftUI about the changes of an `@Observable` class, so that no view misses one.
///
/// SwiftUI shows the changes that wait before it takes one with another animation, and it does that while a property is
/// about to change. A view that it runs at this moment still reads the old value, and nobody tells it about the new one:
/// an old text would stay on the screen for good. So a change is announced again until no view has read anything meanwhile.
///
/// Every `@Observable` class of this module has it in place of the one that the macro would add:
///
///     @ObservationIgnored private let _$observationRegistrar = FyreObservationRegistrar()
/// Only for the probe of #275, never merged: how often SwiftUI has run a body.
enum ProbeRuns {
    nonisolated(unsafe) static var counts: [String: Int] = [:]
    static func note(_ name: String) { counts[name, default: 0] += 1 }
}

struct FyreObservationRegistrar {
    /// How often a property of any of these classes has been read. All of them belong to the main actor.
    private nonisolated(unsafe) static var reads = 0
    /// Whether nobody hears of a change now.
    private nonisolated(unsafe) static var isSilent = false
    #if DEBUG
    /// Hears whenever a property of an object is read. Tests find out with it which views SwiftUI follows an element for.
    nonisolated(unsafe) static var onRead: ((AnyObject) -> Void)?
    #endif

    private let registrar = ObservationRegistrar()

    /// Makes changes that no view hears of.
    @MainActor
    static func silently(_ change: () -> Void) {
        isSilent = true
        defer { isSilent = false }
        change()
    }

    func access<Subject: Observable, Member>(_ subject: Subject, keyPath: KeyPath<Subject, Member>) {
        Self.reads &+= 1
        #if DEBUG
        Self.onRead?(subject as AnyObject)
        #endif
        registrar.access(subject, keyPath: keyPath)
    }

    func willSet<Subject: Observable, Member>(_ subject: Subject, keyPath: KeyPath<Subject, Member>) {
        guard !Self.isSilent else { return }
        // Twice is mostly enough. Some observers read the property again each time, so there has to be an end.
        for _ in 0..<4 {
            let reads = Self.reads
            registrar.willSet(subject, keyPath: keyPath)
            if Self.reads == reads { break }
        }
    }

    func didSet<Subject: Observable, Member>(_ subject: Subject, keyPath: KeyPath<Subject, Member>) {
        if !Self.isSilent { registrar.didSet(subject, keyPath: keyPath) }
    }

    func withMutation<Subject: Observable, Member, Result>(
        of subject: Subject, keyPath: KeyPath<Subject, Member>, _ mutation: () throws -> Result
    ) rethrows -> Result {
        willSet(subject, keyPath: keyPath)
        defer { didSet(subject, keyPath: keyPath) }
        return try mutation()
    }
}
