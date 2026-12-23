import SwiftUI
import UniformTypeIdentifiers

#if os(iOS) || os(macOS) || os(visionOS)
/// Takes what people drop on an element, for `dropDestination` and `onDrop`.
struct FyreDropTarget<Content: View>: View {
    let content: Content
    /// `nil` stands for everything that a page can get.
    var types: [UTType]?
    let event: String
    let isTargetedEvent: String?

    private let target = FyreTransferTarget()

    @State private var isTargeted = false

    var body: some View {
        let element = target.element
        let types = types ?? element?.readableTypes ?? []
        content.onDrop(of: types, delegate: Delegate(types: types) { items, location in
            let detail = FyreTransferDetail(location: FyreTransferDetail.Location(location))
            return element?.receive(items, as: event, adding: detail) ?? false
        } setTargeted: { newValue in
            guard isTargeted != newValue else { return }
            isTargeted = newValue
            guard let element, !element.isFrozen, let isTargetedEvent else { return }
            element.session.dispatchCustomEvent(
                element.node.id,
                name: isTargetedEvent,
                detail: ["isTargeted": newValue]
            )
        })
    }

    private struct Delegate: DropDelegate {
        let types: [UTType]
        let receive: ([[NSItemProvider]], CGPoint) -> Bool
        let setTargeted: (Bool) -> Void

        func dropEntered(info: DropInfo) { setTargeted(true) }
        func dropExited(info: DropInfo) { setTargeted(false) }

        func performDrop(info: DropInfo) -> Bool {
            setTargeted(false)
            return receive(items(in: info), info.location)
        }

        /// What the user has dropped. If an item cannot be loaded one way, there can be another.
        private func items(in info: DropInfo) -> [[NSItemProvider]] {
            let items = info.itemProviders(for: types)
            #if os(macOS)
            // SwiftUI goes by the end of an address. So it takes a link to a.png for a picture, which it cannot load, and
            // it fetches a whole file from iCloud. It does neither if it is asked for addresses only.
            let texts = [UTType.url, .utf8PlainText].filter { text in types.contains { text.conforms(to: $0) } }
            let addresses = info.itemProviders(for: [.fileURL] + texts)
            let folders = info.itemProviders(for: [.directory])
            guard addresses.count == items.count, folders.count == items.count else { return items.map { [$0] } }
            return items.indices.compactMap { index in
                let (item, address) = (items[index], addresses[index])
                if item.registeredTypeIdentifiers.isEmpty || !folders[index].registeredTypeIdentifiers.isEmpty { return nil }
                return address.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) ? [address] : [item, address]
            }
            #else
            return items.map { [$0] }
            #endif
        }
    }
}
#endif
