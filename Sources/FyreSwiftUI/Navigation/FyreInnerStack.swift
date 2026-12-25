import FyreBridge

/// A `<NavigationStack>` further inside of a page, for example in a tab, in which the user has opened other pages.
struct FyreInnerStack: Equatable {
    /// The ``FyreNode/viewID`` of the element.
    let id: FyreNodeID
    /// The page that covers everything below it and has this stack.
    var placeID: NavigationCoordinator.StackEntry.ID
    /// The page that was there when the user has opened the first other one.
    var first: NavigationCoordinator.StackEntry
    var path: [NavigationCoordinator.StackEntry]

    /// Whether the stack shows the page with this key, or goes back to it.
    func shows(_ entryKey: NavigationCoordinator.StackEntry.ID) -> Bool {
        !path.isEmpty && (first.id == entryKey || path.contains { $0.id == entryKey })
    }

    func replacing(_ old: NavigationCoordinator.StackEntry.ID, with new: NavigationCoordinator.StackEntry) -> FyreInnerStack {
        FyreInnerStack(
            id: id,
            placeID: placeID == old ? new.id : placeID,
            first: first.id == old ? new : first,
            path: path.map { $0.id == old ? new : $0 }
        )
    }
}
