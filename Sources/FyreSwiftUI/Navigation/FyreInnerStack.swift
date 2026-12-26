import FyreBridge

/// A `<NavigationStack>` further inside of a page, for example in a tab, and where it is there.
struct FyreStackOnPage: Codable, Equatable {
    /// The ``FyreNode/viewID`` of the element.
    var id: FyreNodeID
    /// Its attribute `id`.
    var explicitID: String?
    /// The tags around it, and the values of the tabs.
    var tags: [String] = []
    /// How many others in the same tags come before it.
    var position = 0

    /// Whether this is the same stack on another page: the one with the same `id`, or in the same tags and tabs.
    func isSame(as other: FyreStackOnPage) -> Bool {
        if let explicitID, let otherID = other.explicitID { return explicitID == otherID }
        return tags == other.tags && position == other.position
    }
}

/// Such a stack, in which the user has opened other pages.
struct FyreInnerStack: Codable, Equatable {
    var stack: FyreStackOnPage
    /// The native page that covers everything below it and has this stack.
    let placeID: NavigationCoordinator.StackEntry.ID
    /// The page that was there when the user has opened the first other one.
    var first: NavigationCoordinator.StackEntry
    var path: [NavigationCoordinator.StackEntry]

    /// The ``FyreNode/viewID`` of the element.
    var id: FyreNodeID { stack.id }

    /// Whether both are at the same place on the screen. After a page without stacks, another one has another ``id`` there.
    func isSame(as other: FyreInnerStack) -> Bool {
        id == other.id || placeID == other.placeID && stack.isSame(as: other.stack)
    }

    /// Whether the stack shows the entry with this key, or goes back to it.
    func shows(_ entryKey: String) -> Bool {
        !path.isEmpty && (first.entryKey == entryKey || path.contains { $0.entryKey == entryKey })
    }

    /// The pages to which the user goes back from another one.
    func pages(below id: NavigationCoordinator.StackEntry.ID) -> [NavigationCoordinator.StackEntry] {
        Array(([first] + path).prefix { $0.id != id })
    }

    /// The same stack, with a native page that shows another entry now.
    func updating(_ entry: NavigationCoordinator.StackEntry) -> FyreInnerStack {
        changing { $0 == entry ? entry : $0 }
    }

    /// The same stack, with another entry in the place of an old one.
    func replacing(_ entryKey: String, with entry: NavigationCoordinator.StackEntry) -> FyreInnerStack {
        changing { $0.entryKey == entryKey ? entry : $0 }
    }

    private func changing(_ change: (NavigationCoordinator.StackEntry) -> NavigationCoordinator.StackEntry) -> FyreInnerStack {
        FyreInnerStack(stack: stack, placeID: placeID, first: change(first), path: path.map(change))
    }
}
