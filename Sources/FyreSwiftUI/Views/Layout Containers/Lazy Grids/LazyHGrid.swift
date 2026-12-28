//
//  LazyHGrid.swift
//  FyreSwiftUI
//

import SwiftUI

/// Grid that grows horizontally.
struct LazyHGrid: View {
    let node: FyreNode
    let session: FyreTabSession?

    private var rows: [GridItem] {
        node.gridItems(for: "rows", session: session)
    }

    private var alignment: VerticalAlignment {
        node.words(for: "alignment", VerticalAlignmentParseStrategy(), session: session) ?? .center
    }

    private var spacing: CGFloat? {
        node.nonNegativeCGFloat(for: "spacing", session: session)
    }

    private var pinnedViews: PinnedScrollableViews {
        node.words(for: "pinnedViews", PinnedScrollableViewsParseStrategy(), session: session) ?? []
    }

    var body: some View {
        SwiftUI.LazyHGrid(
            rows: rows,
            alignment: alignment,
            spacing: spacing,
            pinnedViews: pinnedViews
        ) {
            FyreRows(parent: node, container: FyreRowContainer(axis: .horizontal))
        }
    }
}

extension FyreNode {
    /// The `columns` or `rows` of a grid, which are JSON. Without them, there is one, and it takes all the space.
    func gridItems(for name: String, session: FyreTabSession?) -> [GridItem] {
        let items: [GridTrack]? = json(for: name, example: #"[{"size": {"adaptive": {"minimum": 80}}}]"#, session: session)
        return items.map { $0.map(\.item) } ?? [GridItem(.flexible())]
    }
}

/// A column or row of a grid. Its `size` is `"flexible"`, or an object with one of these:
/// - `fixed`: `{"fixed": 80}`
/// - `flexible`: `{"flexible": {"minimum": 50, "maximum": 100}}`, where both can be left out
/// - `adaptive`: `{"adaptive": {"minimum": 80, "maximum": 120}}`, where `maximum` can be left out
///
/// `spacing` and `alignment` stand next to the `size`: `{"size": "flexible", "spacing": 8, "alignment": "topLeading"}`.
private struct GridTrack: Decodable {
    let item: GridItem

    private enum Key: CodingKey { case size, spacing, alignment }
    private enum SizeKey: CodingKey { case fixed, flexible, adaptive }
    private enum BoundsKey: CodingKey { case minimum, maximum }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        item = GridItem(
            try Self.size(in: values),
            spacing: try values.length(.spacing),
            alignment: try values.decodeIfPresent(String.self, forKey: .alignment).map(AlignmentParseStrategy().parse)
        )
    }

    private static func size(in values: KeyedDecodingContainer<Key>) throws -> GridItem.Size {
        if let word = try? values.decode(String.self, forKey: .size) {
            guard word == "flexible" else { throw PlainWordsError.unknown }
            return .flexible()
        }
        let size = try values.nestedContainer(keyedBy: SizeKey.self, forKey: .size)
        if let length = try size.length(.fixed) { return .fixed(length) }
        let isAdaptive = size.contains(.adaptive)
        let bounds = try size.nestedContainer(keyedBy: BoundsKey.self, forKey: isAdaptive ? .adaptive : .flexible)
        let maximum = try bounds.length(.maximum) ?? .infinity
        guard isAdaptive else {
            let minimum = try bounds.length(.minimum) ?? 10
            return .flexible(minimum: minimum, maximum: max(minimum, maximum))
        }
        // SwiftUI puts as many columns into the grid as fit, so it would never end with columns of no width.
        guard let minimum = try bounds.length(.minimum).map({ max($0, 1) }) else { throw PlainWordsError.unknown }
        return .adaptive(minimum: minimum, maximum: max(minimum, maximum))
    }
}

extension KeyedDecodingContainer {
    /// A length of a grid, which is never below zero, or `nil` if it is left out.
    fileprivate func length(_ key: Key) throws -> CGFloat? {
        guard let value = try decodeIfPresent(Double.self, forKey: key) else { return nil }
        guard value >= 0 else { throw PlainWordsError.unknown }
        return CGFloat(limiting: value)
    }
}
