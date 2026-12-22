#if os(macOS)
import AppKit

/// What VoiceOver gets to know about an element on a Mac.
public struct AccessibilityElement: Equatable, CustomStringConvertible {
    public var role: String
    public var label: String?
    public var value: String?
    public var valueDescription: String?
    public var help: String?
    public var isEnabled: Bool
    public var isSelected: Bool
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
        isEnabled = object.attribute("isAccessibilityEnabled", "AXEnabled") as? Bool ?? true
        isSelected = object.attribute("isAccessibilitySelected", "AXSelected") as? Bool ?? false
        children = object.accessibilityElements
    }

    /// This element, and all those inside it.
    public var all: [AccessibilityElement] { [self] + children.flatMap(\.all) }

    /// Does what VoiceOver does when the user activates the element, and says whether the element handles that.
    @MainActor
    public func press() -> Bool { (object as AnyObject).accessibilityPerformPress?() ?? false }

    public static func == (left: Self, right: Self) -> Bool { left.description == right.description }

    public var description: String {
        let texts = [("label", label), ("value", value), ("description", valueDescription), ("help", help)]
        let words = [role] + texts.compactMap { name, text in text.map { "\(name)=\($0)" } }
            + (isEnabled ? [] : ["disabled"]) + (isSelected ? ["selected"] : [])
        let lines = children.flatMap { $0.description.split(separator: "\n") }.map { "  \($0)" }
        return ([words.joined(separator: " ")] + lines).joined(separator: "\n")
    }
}

extension HostedWindow {
    /// The elements that VoiceOver finds in the view.
    public var accessibilityElements: [AccessibilityElement] {
        withAccessibility { hosting.accessibilityElements }
    }

    /// The elements that VoiceOver finds in the toolbar.
    public var toolbarAccessibilityElements: [AccessibilityElement] {
        withAccessibility { (window.toolbar?.items ?? []).compactMap(\.view).flatMap(\.accessibilityElements) }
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
    fileprivate var accessibilityElements: [AccessibilityElement] {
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
