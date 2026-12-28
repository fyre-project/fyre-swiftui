import SwiftUI

struct AnyTabViewStyle: SyntaxConvertible, Sendable, Equatable {
    enum PageIndexDisplayMode: String, Sendable, Equatable {
        case automatic
        case always
        case never
    }

    #if os(watchOS)
    /// How a page of `.verticalPage(transitionStyle:)` becomes the next one.
    enum VerticalTransition: String, Sendable, Equatable {
        case automatic, blur, identity
    }
    #endif

    enum Style: Sendable, Equatable {
        case automatic
        #if !os(macOS)
        case page(indexDisplayMode: PageIndexDisplayMode?)
        #endif
        #if os(watchOS)
        case carousel
        case verticalPage(VerticalTransition)
        #else
        case sidebarAdaptable
        case tabBarOnly
        #endif
        #if os(macOS)
        case grouped
        #endif
    }

    let style: Style

    init?(syntax: ModifierExpr) {
        switch syntax {
        case .member:
            guard let parsed = Self.parseMember(syntax) else {
                return nil
            }
            self.style = parsed

        case .call(let call):
            guard let parsed = Self.parseCall(call) else {
                return nil
            }
            self.style = parsed

        default:
            return nil
        }
    }

    private static func parseMember(_ syntax: ModifierExpr) -> Style? {
        if syntax.memberName(allowingBases: ["TabViewStyle", "DefaultTabViewStyle", "AutomaticTabViewStyle"]) == "automatic" {
            return .automatic
        }
        #if !os(macOS)
        if syntax.memberName(allowingBases: ["TabViewStyle", "PageTabViewStyle"]) == "page" {
            return .page(indexDisplayMode: nil)
        }
        #endif
        #if os(watchOS)
        if syntax.memberName(allowingBases: ["TabViewStyle", "CarouselTabViewStyle"]) == "carousel" {
            return .carousel
        }
        if syntax.memberName(allowingBases: ["TabViewStyle", "VerticalPageTabViewStyle"]) == "verticalPage" {
            return .verticalPage(.automatic)
        }
        #else
        if syntax.memberName(allowingBases: ["TabViewStyle", "SidebarAdaptableTabViewStyle"]) == "sidebarAdaptable" {
            return .sidebarAdaptable
        }
        if syntax.memberName(allowingBases: ["TabViewStyle", "TabBarOnlyTabViewStyle"]) == "tabBarOnly" {
            return .tabBarOnly
        }
        #endif
        #if os(macOS)
        if syntax.memberName(allowingBases: ["TabViewStyle", "GroupedTabViewStyle"]) == "grouped" {
            return .grouped
        }
        #endif
        return nil
    }

    private static func parseCall(_ call: ModifierCall) -> Style? {
        if call.isInitializerCall(for: ["DefaultTabViewStyle", "AutomaticTabViewStyle"], allowImplicitInit: false) {
            return call.arguments.isEmpty ? .automatic : nil
        }
        #if os(watchOS)
        if call.isInitializerCall(for: "CarouselTabViewStyle", allowImplicitInit: false) {
            return call.arguments.isEmpty ? .carousel : nil
        }
        if call.isInitializerCall(for: "VerticalPageTabViewStyle", allowImplicitInit: false) {
            return call.arguments.isEmpty ? .verticalPage(.automatic) : nil
        }
        if call.callee.memberName(allowingBases: ["TabViewStyle", "VerticalPageTabViewStyle"]) == "verticalPage", call.arguments.count == 1,
           let name = call.argument(named: "transitionStyle")?.expression.memberName(
               allowingBases: ["VerticalPageTabViewStyle.TransitionStyle", "TransitionStyle"]
           ),
           let transition = VerticalTransition(rawValue: name) {
            return .verticalPage(transition)
        }
        #else
        if call.isInitializerCall(for: "SidebarAdaptableTabViewStyle", allowImplicitInit: false) {
            return call.arguments.isEmpty ? .sidebarAdaptable : nil
        }
        if call.isInitializerCall(for: "TabBarOnlyTabViewStyle", allowImplicitInit: false) {
            return call.arguments.isEmpty ? .tabBarOnly : nil
        }
        #endif
        #if os(macOS)
        if call.isInitializerCall(for: "GroupedTabViewStyle", allowImplicitInit: false) {
            return call.arguments.isEmpty ? .grouped : nil
        }
        #else
        if call.isInitializerCall(for: "PageTabViewStyle", allowImplicitInit: false) {
            return parsePageCallArguments(call)
        }
        if call.callee.memberName(allowingBases: ["TabViewStyle", "PageTabViewStyle"]) == "page" {
            return parsePageCallArguments(call)
        }
        #endif
        return nil
    }

    #if !os(macOS)
    private static func parsePageCallArguments(_ call: ModifierCall) -> Style? {
        if call.arguments.isEmpty {
            return .page(indexDisplayMode: nil)
        }
        guard call.arguments.count == 1,
              let modeArg = call.argument(named: "indexDisplayMode"),
              let modeName = modeArg.expression.memberName(
                  allowingBases: ["PageTabViewStyle.IndexDisplayMode", "IndexDisplayMode"]
              ),
              let mode = PageIndexDisplayMode(rawValue: modeName)
        else {
            return nil
        }
        return .page(indexDisplayMode: mode)
    }
    #endif
}

@MainActor
private func _unbox(style: some TabViewStyle, on view: some View) -> AnyView {
    AnyView(view.tabViewStyle(style))
}

extension View {
    @MainActor
    func tabViewStyle(_ style: AnyTabViewStyle) -> AnyView {
        switch style.style {
        case .automatic:
            return _unbox(style: .automatic, on: self)
        #if !os(macOS)
        case .page(let indexDisplayMode):
            switch indexDisplayMode {
            case .none:
                return _unbox(style: .page, on: self)
            case .automatic:
                return _unbox(style: .page(indexDisplayMode: .automatic), on: self)
            case .always:
                return _unbox(style: .page(indexDisplayMode: .always), on: self)
            case .never:
                return _unbox(style: .page(indexDisplayMode: .never), on: self)
            }
        #endif
        #if os(watchOS)
        case .carousel:
            return _unbox(style: .carousel, on: self)
        case .verticalPage(.automatic):
            return _unbox(style: .verticalPage, on: self)
        case .verticalPage(.blur):
            return _unbox(style: .verticalPage(transitionStyle: .blur), on: self)
        case .verticalPage(.identity):
            return _unbox(style: .verticalPage(transitionStyle: .identity), on: self)
        #else
        case .sidebarAdaptable:
            return _unbox(style: .sidebarAdaptable, on: self)
        case .tabBarOnly:
            return _unbox(style: .tabBarOnly, on: self)
        #endif
        #if os(macOS)
        case .grouped:
            return _unbox(style: .grouped, on: self)
        #endif
        }
    }
}
