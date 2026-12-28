import SwiftUI

// MARK: - ToolbarPlacement

extension ToolbarPlacement: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        #if os(macOS)
        if let call = syntax.callValue, call.callee.memberName(allowingBase: "ToolbarPlacement") == "accessoryBar", call.arguments.count == 1,
           let id: String = call.argument(named: "id") {
            self = .accessoryBar(id: id)
            return
        }
        #endif
        // Parse member access like .automatic, .navigationBar, .bottomBar, ToolbarPlacement.tabBar, etc.
        guard let name = syntax.memberName(allowingBase: "ToolbarPlacement") else {
            return nil
        }

        switch name {
        case "automatic":
            self = .automatic
        #if !os(macOS) && !os(tvOS)
        case "bottomBar":
            self = .bottomBar
        #endif
        #if !os(macOS)
        case "navigationBar":
            self = .navigationBar
        #endif
        #if !os(macOS) && !os(watchOS)
        case "tabBar":
            self = .tabBar
        #endif
        #if os(iOS)
        case "statusBar":
            guard #available(iOS 27.0, *) else { return nil }
            self = .statusBar
        #endif
        #if os(macOS)
        case "windowToolbar":
            self = .windowToolbar
        #endif
        #if os(visionOS)
        case "bottomOrnament":
            self = .bottomOrnament
        #endif
        default:
            return nil
        }
    }
}

// MARK: - ToolbarRole

extension ToolbarRole: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        guard let name = syntax.memberName(allowingBase: "ToolbarRole") else {
            return nil
        }

        switch name {
        case "automatic":
            self = .automatic
        #if !os(macOS)
        case "navigationStack":
            self = .navigationStack
        #endif
        #if os(iOS) || os(visionOS)
        case "browser":
            self = .browser
        #endif
        #if !os(tvOS) && !os(watchOS)
        case "editor":
            self = .editor
        #endif
        default:
            return nil
        }
    }
}

// MARK: - ToolbarTitleDisplayMode

extension ToolbarTitleDisplayMode: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        guard let name = syntax.memberName(allowingBase: "ToolbarTitleDisplayMode") else {
            return nil
        }

        switch name {
        case "automatic":
            self = .automatic
        case "inline":
            self = .inline
        #if !os(tvOS) && !os(watchOS)
        case "inlineLarge":
            self = .inlineLarge
        #endif
        #if !os(macOS) && !os(tvOS)
        case "large":
            self = .large
        #endif
        default:
            return nil
        }
    }
}

// MARK: - Visibility

extension Visibility: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        guard let name = syntax.memberName(allowingBase: "Visibility") else {
            return nil
        }

        switch name {
        case "automatic":
            self = .automatic
        case "visible":
            self = .visible
        case "hidden":
            self = .hidden
        default:
            return nil
        }
    }
}

extension ToolbarDefaultItemKind: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBase: "ToolbarDefaultItemKind") {
        case "sidebarToggle": self = .sidebarToggle
        #if !os(tvOS) && !os(watchOS)
        case "title": self = .title
        case "search":
            self = .search
        #endif
        default: return nil
        }
    }
}

// MARK: - ContentToolbarPlacement

extension ContentToolbarPlacement: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        #if os(iOS) || os(visionOS)
        if let name = syntax.memberName(allowingBase: "ContentToolbarPlacement") {
            switch name {
            case "tabViewSidebar":
                self = .tabViewSidebar
                return
            default:
                return nil
            }
        }
        #endif
        return nil
    }
}

// MARK: - ColorScheme

extension ColorScheme: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        guard let name = syntax.memberName(allowingBase: "ColorScheme") else {
            return nil
        }

        switch name {
        case "light":
            self = .light
        case "dark":
            self = .dark
        default:
            return nil
        }
    }
}
