#if os(macOS)
import Accessibility
import AppKit

/// What VoiceOver gets to know about an element on a Mac.
public struct AccessibilityElement: Equatable, CustomStringConvertible {
    public var role: String
    public var label: String?
    public var value: String?
    public var valueDescription: String?
    public var help: String?
    /// More that VoiceOver can tell, each as "label: value".
    public var customContent: [String]
    public var isEnabled: Bool
    public var isSelected: Bool
    /// The actions that VoiceOver offers for the element, besides pressing it.
    public let actions: [NSAccessibilityCustomAction]
    /// Where the element is on the screen. VoiceOver draws its box there, and clicks its middle.
    public var frame: CGRect
    public var children: [AccessibilityElement]

    private let object: NSObject

    @MainActor
    init(_ object: NSObject) {
        self.object = object
        let subrole = object.attribute("accessibilitySubrole", "AXSubrole") as? String
        role = [object.attribute("accessibilityRole", "AXRole") as? String, subrole]
            .compactMap(\.self).joined(separator: "/")
        label = object.text("accessibilityLabel", "AXDescription") ?? object.text("accessibilityTitle", "AXTitle")
        value = object.text("accessibilityValue", "AXValue")
        valueDescription = object.text("accessibilityValueDescription", "AXValueDescription")
        help = object.text("accessibilityHelp", "AXHelp")
        let more = object.attribute("accessibilityCustomContent", "AXCustomContent") as? [AXCustomContent]
        customContent = more?.map { "\($0.label): \($0.value)" } ?? []
        isEnabled = object.attribute("isAccessibilityEnabled", "AXEnabled") as? Bool ?? true
        isSelected = object.attribute("isAccessibilitySelected", "AXSelected") as? Bool ?? false
        actions = object.attribute("accessibilityCustomActions", "AXCustomActions") as? [NSAccessibilityCustomAction] ?? []
        frame = (object.attribute("accessibilityFrame", "AXFrame") as? NSValue)?.rectValue ?? .zero
        children = object.accessibilityElements
    }

    /// This element, and all those inside it.
    public var all: [AccessibilityElement] { [self] + children.flatMap(\.all) }

    /// Does what VoiceOver does when the user activates the element, and says whether the element handles that. Before macOS
    /// 26, the back button of a stack says no, but goes back.
    @MainActor
    public func press() -> Bool { (object as AnyObject).accessibilityPerformPress?() ?? false }

    /// Does what VoiceOver does when the user chooses the action with this name.
    @MainActor
    public func perform(actionNamed name: String) {
        guard let action = actions.first(where: { $0.name == name }) else { return }
        if let handler = action.handler {
            _ = handler()
        } else if let selector = action.selector {
            _ = NSApplication.shared.sendAction(selector, to: action.target, from: action)
        }
    }

    /// Does what VoiceOver does when the user raises the value of the element. Before macOS 26, a slider moves then, but says
    /// that it does not.
    @MainActor
    public func increment() { _ = (object as AnyObject).accessibilityPerformIncrement?() }

    /// Whether both say the same, wherever they are.
    public static func == (left: Self, right: Self) -> Bool {
        left.words == right.words && left.children == right.children
    }

    /// Whether both are at the same place. A page puts its elements on whole pixels at every level, so they can be a bit
    /// off (#87).
    public func isAtPlace(of other: Self) -> Bool {
        let differences = [
            frame.minX - other.frame.minX, frame.minY - other.frame.minY,
            frame.width - other.frame.width, frame.height - other.frame.height,
        ]
        return differences.allSatisfy { abs($0) <= 1 }
    }

    private var words: [String] {
        let texts = [("label", label), ("value", value), ("description", valueDescription), ("help", help)]
        return [role] + texts.compactMap { name, text in text.map { "\(name)=\($0)" } } + customContent
            + (isEnabled ? [] : ["disabled"]) + (isSelected ? ["selected"] : [])
    }

    public var description: String {
        let line = (words + ["\(frame)"]).joined(separator: " ")
        let lines = children.flatMap { $0.description.split(separator: "\n") }.map { "  \($0)" }
        return ([line] + lines).joined(separator: "\n")
    }
}

extension HostedWindow {
    /// The elements that VoiceOver finds in the view.
    public var accessibilityElements: [AccessibilityElement] {
        withAccessibility { hosting.accessibilityElements }
    }

    /// What the sheets in front of the window tell VoiceOver.
    public var sheetAccessibilityElements: [AccessibilityElement] {
        withAccessibility { window.sheets.compactMap(\.contentView).flatMap(\.accessibilityElements) }
    }

    /// The elements that VoiceOver finds in the toolbar.
    public var toolbarAccessibilityElements: [AccessibilityElement] { accessibilityElements { _ in true } }

    /// The elements that VoiceOver finds in some items of the toolbar.
    public func accessibilityElements(inToolbarItems isMeant: (NSToolbarItem) -> Bool) -> [AccessibilityElement] {
        withAccessibility {
            (window.toolbar?.items ?? []).filter(isMeant).compactMap(\.view).flatMap(\.accessibilityElements)
        }
    }

    /// The element that VoiceOver finds under the pointer at a point in SwiftUI's global coordinates.
    public func accessibilityElement(at point: CGPoint) -> AccessibilityElement? {
        withAccessibility {
            let place = window.convertPoint(toScreen: NSPoint(x: point.x, y: window.frame.height - point.y))
            return (hosting.accessibilityHitTest(place) as? NSObject).map(AccessibilityElement.init)
        }
    }

    /// SwiftUI only makes the elements while VoiceOver or a similar app runs. This tells this process that one does.
    private func withAccessibility<Result>(_ read: () -> Result) -> Result {
        let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        NSApplication.shared.perform(set, with: true, with: "AXEnhancedUserInterface")
        defer { NSApplication.shared.perform(set, with: false, with: "AXEnhancedUserInterface") }
        layout()
        return read()
    }
}

extension NSObject {
    @MainActor
    public var accessibilityElements: [AccessibilityElement] {
        (attribute("accessibilityChildren", "AXChildren") as? [NSObject] ?? []).map(AccessibilityElement.init)
    }

    fileprivate func text(_ property: String, _ attribute: String) -> String? {
        // The value of some elements is another element.
        let value = self.attribute(property, attribute)
        guard value is String || value is NSNumber else { return nil }
        let text = value.map { "\($0)" }
        return text?.isEmpty == true ? nil : text
    }

    /// The rows of a table only know the names of attributes, the elements of SwiftUI only the properties.
    fileprivate func attribute(_ property: String, _ attribute: String) -> Any? {
        if responds(to: NSSelectorFromString(property)) { return value(forKey: property) }
        let read = NSSelectorFromString("accessibilityAttributeValue:")
        return responds(to: read) ? perform(read, with: attribute)?.takeUnretainedValue() : nil
    }
}
#endif
