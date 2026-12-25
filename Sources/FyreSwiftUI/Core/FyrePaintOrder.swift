//
//  FyrePaintOrder.swift
//  FyreSwiftUI
//

import FyreBridge

/// The order in which the elements on the screen are painted, which is that of the page.
///
/// Each one has a number in ``FyreNode/treePaintOrder``, with room around it, so that a new element gets one without the
/// others getting new ones. Only the elements on the screen have one, so a new row costs nothing for the rest of the page.
@MainActor
struct FyrePaintOrder {
    /// The elements with a number, from the back to the front.
    private var ids: [FyreNodeID] = []

    /// Numbers are above 0 and below this. A `zIndex` keeps them apart only up to 16,383.
    private var end = 16_384

    /// How far apart the numbers have been when all got new ones.
    private var spacing = 0

    /// Whether the elements can be in another order now, because the page has come anew.
    var isStale = false

    /// Gives a number to each element of `shown` that has none, and takes it from those in `hidden` and those that are gone.
    /// Returns the elements whose number has changed.
    mutating func place(_ shown: [FyreNode], hidden: Set<FyreNodeID>, node: (FyreNodeID) -> FyreNode?) -> [FyreNode] {
        // An element that a script has moved is a new one with the same id, which has no number yet.
        var placed = ids.compactMap { hidden.contains($0) ? nil : node($0) }.filter { $0.treePaintOrder > 0 }
        var known = Set(placed.map(\.id))
        var added = shown.filter { known.insert($0.id).inserted }
        guard !added.isEmpty || isStale else {
            ids = placed.map(\.id)
            return []
        }

        var order = FyreDocumentOrder()
        if isStale {
            placed.sort { order.isBefore($0, $1) }
        }
        added.sort { order.isBefore($0, $1) }
        var all: [FyreNode] = []
        all.reserveCapacity(placed.count + added.count)
        var next = 0
        for element in added {
            var low = next
            var high = placed.count
            while low < high {
                let middle = (low + high) / 2
                if order.isBefore(placed[middle], element) {
                    low = middle + 1
                } else {
                    high = middle
                }
            }
            all += placed[next..<low]
            all.append(element)
            next = low
        }
        all += placed[next...]
        ids = all.map(\.id)

        if !isStale, number(Set(added.map(\.id)), in: all) {
            return added
        }
        isStale = false
        end = max(16_384, all.count + 1)
        spacing = max(1, end / 2 / (all.count + 1))
        var changed: [FyreNode] = []
        for (index, element) in all.enumerated() where element.treePaintOrder != spacing * (index + 1) {
            element.treePaintOrder = spacing * (index + 1)
            changed.append(element)
        }
        return changed
    }

    /// Gives the new elements numbers between those of their neighbors, or says that there is no room.
    private func number(_ new: Set<FyreNodeID>, in all: [FyreNode]) -> Bool {
        var index = 0
        var previous = 0
        while index < all.count {
            guard new.contains(all[index].id) else {
                previous = all[index].treePaintOrder
                index += 1
                continue
            }
            var after = index
            while after < all.count, new.contains(all[after].id) { after += 1 }
            let count = after - index
            let following = after < all.count ? all[after].treePaintOrder : min(end, previous + spacing * (count + 1))
            guard following - previous > count else { return false }
            for offset in 0..<count {
                all[index + offset].treePaintOrder = previous + (following - previous) * (offset + 1) / (count + 1)
            }
            previous = all[after - 1].treePaintOrder
            index = after
        }
        return true
    }
}

/// Which of two elements comes first in the page. It remembers what it has counted.
@MainActor
struct FyreDocumentOrder {
    private var paths: [ObjectIdentifier: [FyreNode]] = [:]
    private var positions: [ObjectIdentifier: [ObjectIdentifier: Int]] = [:]

    mutating func isBefore(_ first: FyreNode, _ second: FyreNode) -> Bool {
        let firstPath = path(to: first)
        let secondPath = path(to: second)
        for (one, other) in zip(firstPath, secondPath) where one !== other {
            return position(of: one) < position(of: other)
        }
        // One of them is inside of the other, and comes after it.
        return firstPath.count < secondPath.count
    }

    /// The element and all around it, from the outside in.
    private mutating func path(to node: FyreNode) -> [FyreNode] {
        if let path = paths[ObjectIdentifier(node)] { return path }
        var path = Array(sequence(first: node, next: \.parent))
        path.reverse()
        paths[ObjectIdentifier(node)] = path
        return path
    }

    /// The place of an element among the children of its parent.
    private mutating func position(of node: FyreNode) -> Int {
        guard let parent = node.parent else { return 0 }
        let key = ObjectIdentifier(parent)
        if positions[key] == nil {
            positions[key] = Dictionary(
                parent.rawChildren.enumerated().map { (ObjectIdentifier($0.element), $0.offset) },
                uniquingKeysWith: { first, _ in first }
            )
        }
        return positions[key]?[ObjectIdentifier(node)] ?? 0
    }
}
