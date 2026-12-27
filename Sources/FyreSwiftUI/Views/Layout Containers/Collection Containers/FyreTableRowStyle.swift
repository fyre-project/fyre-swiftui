//
//  FyreTableRowStyle.swift
//  FyreSwiftUI
//

import SwiftUI

#if !os(tvOS) && !os(watchOS)

/// What the style of a `<TableRow>` says about the row, as far as SwiftUI can do it with a row of a table.
extension TableRowContent<FyreTableRowItem> {
    func fyreModifiers(
        of row: FyreTableRowItem, in table: FyreElementContext?
    ) -> some TableRowContent<FyreTableRowItem> {
        let content = fyreContextMenu(of: row, in: table).fyreDraggable(of: row, in: table).fyreItemProvider(of: row, in: table)
            .fyreDropDestination(of: row, in: table)
        #if os(macOS)
        return content.fyreHover(of: row, in: table)
        #else
        return content
        #endif
    }

    @TableRowBuilder<FyreTableRowItem>
    private func fyreContextMenu(
        of row: FyreTableRowItem, in table: FyreElementContext?
    ) -> some TableRowContent<FyreTableRowItem> {
        let menu = row.modifiers.last(ContextMenuModifier.self)
        if let table, case .menuItems(let items)? = menu {
            contextMenu { table.view(items, of: row.node).fyreItemEnvironment() }
        } else if let table, case .menuItemsWithPreview(let items, let preview)? = menu {
            contextMenu {
                table.view(items, of: row.node).fyreItemEnvironment()
            } preview: {
                table.view(preview, of: row.node)
            }
        } else {
            self
        }
    }

    @TableRowBuilder<FyreTableRowItem>
    private func fyreDraggable(
        of row: FyreTableRowItem, in table: FyreElementContext?
    ) -> some TableRowContent<FyreTableRowItem> {
        switch row.modifiers.last(DraggableModifier.self) {
        case .draggable(.text(let text), _)?: draggable(text)
        case .draggable(.address(let address), _)?:
            if let url = (table?.page(of: row.node) ?? .detached).url(address.text, as: .link) { draggable(url) } else { self }
        case .draggable(.image(let image), _)?: draggable(image)
        case .containerItem?, nil: self
        }
    }

    @TableRowBuilder<FyreTableRowItem>
    private func fyreItemProvider(
        of row: FyreTableRowItem, in table: FyreElementContext?
    ) -> some TableRowContent<FyreTableRowItem> {
        if let modifier = row.modifiers.last(ItemProviderModifier.self) {
            itemProvider(modifier.action(in: table?.page(of: row.node) ?? .detached))
        } else {
            self
        }
    }

    @TableRowBuilder<FyreTableRowItem>
    private func fyreDropDestination(
        of row: FyreTableRowItem, in table: FyreElementContext?
    ) -> some TableRowContent<FyreTableRowItem> {
        if let table, case .dropDestination(let action, _)? = row.modifiers.last(DropDestinationModifier.self) {
            dropDestination(for: FyreTransferItem.self) { items in
                FyreTransferElement(node: row.node, session: table.session, isFrozen: table.isFrozen)
                    .receive(items, as: action)
            }
        } else {
            self
        }
    }

    #if os(macOS)
    @TableRowBuilder<FyreTableRowItem>
    private func fyreHover(
        of row: FyreTableRowItem, in table: FyreElementContext?
    ) -> some TableRowContent<FyreTableRowItem> {
        if let table, case .onHover(let event)? = row.modifiers.last(OnHoverModifier.self) {
            onHover {
                OnHoverModifier.report($0, as: event, of: row.node, in: table.session, isFrozen: table.isFrozen)
            }
        } else {
            self
        }
    }
    #endif
}
#endif
