import Combine
import SwiftUI

extension View {
    /// Does what `onChange` does, and hears of the last value for sure. Use it for every value that can change several times
    /// in one frame, as all can that depend on the engine.
    ///
    /// SwiftUI runs the action of `onChange` only two or three times in a frame, against views that change each other for
    /// ever. It never tells of the later values, not even of the last one. `onReceive` has no such limit.
    func onEveryChange<Value: Equatable>(
        of value: Value, initial: Bool = false, _ action: @escaping (_ oldValue: Value, _ newValue: Value) -> Void
    ) -> some View {
        modifier(EveryChange(value: value, isInitial: initial, action: action))
    }

    /// See ``onEveryChange(of:initial:_:)``.
    func onEveryChange<Value: Equatable>(
        of value: Value, initial: Bool = false, _ action: @escaping () -> Void
    ) -> some View {
        onEveryChange(of: value, initial: initial) { _, _ in action() }
    }

    /// Does what `onGeometryChange` does, and hears of the last value for sure. `action` can get the same value again.
    ///
    /// SwiftUI leaves out a value that was already there in the same frame, also if the view has it in the end.
    func onEveryGeometryChange<Value: Equatable & Sendable>(
        for type: Value.Type,
        of value: @escaping @Sendable (GeometryProxy) -> Value,
        action: @escaping (_ newValue: Value) -> Void
    ) -> some View {
        onGeometryChange(for: Unlike<Value>.self) { Unlike(value: value($0)) } action: { action($0.value) }
    }

    /// Does what `onScrollGeometryChange` does, and hears of the last value for sure.
    ///
    /// SwiftUI only runs the action of its own for the first two values in a frame. When a script scrolls a page and SwiftUI moves the focus in the
    /// same frame, the third one can be where the view stands in the end.
    func onEveryScrollGeometryChange<Value: Equatable>(
        for type: Value.Type,
        of value: @escaping (ScrollGeometry) -> Value,
        action: @escaping (_ oldValue: Value, _ newValue: Value) -> Void
    ) -> some View {
        modifier(EveryScrollGeometryChange(value: value, action: action))
    }

    /// Does what `task(id:)` does, and starts for the last value for sure. `task(id:)` has the same limit as `onChange`.
    func task<ID: Equatable>(every id: ID, _ action: @escaping @MainActor () async -> Void) -> some View {
        modifier(EveryTask(id: id, action: action))
    }
}

private struct EveryChange<Value: Equatable>: ViewModifier {
    /// An object, so that nothing updates when it changes.
    private final class Last { var value: Value? }

    let value: Value
    let isInitial: Bool
    let action: (Value, Value) -> Void

    @State private var last = Last()

    func body(content: Content) -> some View {
        content
            .onReceive(Just(value)) { newValue in
                let oldValue = last.value
                last.value = newValue
                if let oldValue, oldValue != newValue { action(oldValue, newValue) }
            }
            .onAppear(perform: isInitial ? { action(value, value) } : nil)
    }
}

/// Never the same as another one.
private struct Unlike<Value: Sendable>: Equatable, Sendable {
    let value: Value

    static func == (first: Self, second: Self) -> Bool { false }
}

private struct EveryScrollGeometryChange<Value: Equatable>: ViewModifier {
    private final class Last {
        /// SwiftUI computes each value, also those that it does not tell.
        var seen: Value?
        var told: Value?
        var check: Task<Void, Never>?
    }

    let value: (ScrollGeometry) -> Value
    let action: (Value, Value) -> Void

    @State private var last = Last()

    func body(content: Content) -> some View {
        content.onScrollGeometryChange(for: Value.self) { geometry in
            let value = value(geometry)
            last.seen = value
            checkSoon()
            return value
        } action: { oldValue, newValue in
            if newValue != last.told { tell(newValue, after: last.told ?? oldValue) }
            checkSoon()
        }
    }

    private func tell(_ newValue: Value, after oldValue: Value) {
        last.told = newValue
        action(oldValue, newValue)
    }

    /// SwiftUI tells a value in the same turn of the main thread, or never.
    private func checkSoon() {
        guard last.check == nil, last.told != nil, last.seen != last.told else { return }
        last.check = Task {
            last.check = nil
            if let told = last.told, let seen = last.seen, seen != told { tell(seen, after: told) }
        }
    }
}

private struct EveryTask<ID: Equatable>: ViewModifier {
    private final class Work { var task: Task<Void, Never>? }

    let id: ID
    let action: @MainActor () async -> Void

    @State private var work = Work()

    func body(content: Content) -> some View {
        content
            .onEveryChange(of: id, initial: true) {
                work.task?.cancel()
                work.task = Task { await action() }
            }
            .onDisappear { work.task?.cancel() }
    }
}
