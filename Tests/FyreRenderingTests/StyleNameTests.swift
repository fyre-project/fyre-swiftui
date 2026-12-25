import Foundation
@testable import FyreSwiftUI
import Testing
#if SWIFT_PACKAGE
import FyreTestSupport
#endif

/// The names that each modifier for a style takes, on the platform that runs the tests.
@MainActor
@Suite("Names of styles", .oneAtATime)
struct StyleNameTests {
    @Test("A style exists in a page exactly where SwiftUI has it", arguments: [
        ("buttonStyle", "automatic bordered borderedProminent borderless plain", "mac ios tv watch vision"),
        ("buttonStyle", "accessoryBar accessoryBarAction link", "mac"),
        ("buttonStyle", "card", "tv"),
        ("controlGroupStyle", "automatic menu", "mac ios tv vision"),
        ("controlGroupStyle", "compactMenu navigation palette", "mac ios vision"),
        ("datePickerStyle", "automatic", "mac ios watch vision"),
        ("datePickerStyle", "compact graphical", "mac ios vision"),
        ("datePickerStyle", "field stepperField", "mac"),
        ("datePickerStyle", "wheel", "ios watch vision"),
        ("disclosureGroupStyle", "automatic", "mac ios vision"),
        ("formStyle", "automatic columns grouped", "mac ios tv watch vision"),
        ("gaugeStyle", "automatic accessoryCircular accessoryCircularCapacity", "mac ios watch vision"),
        ("gaugeStyle", "accessoryLinear accessoryLinearCapacity linearCapacity", "mac ios watch vision"),
        ("gaugeStyle", "circular linear", "watch"),
        ("groupBoxStyle", "automatic", "mac ios vision"),
        ("indexViewStyle", "page", "ios tv watch vision"),
        ("labelStyle", "automatic iconOnly titleAndIcon titleOnly", "mac ios tv watch vision"),
        ("labeledContentStyle", "automatic", "mac ios tv watch vision"),
        ("menuStyle", "automatic borderlessButton button", "mac ios tv vision"),
        ("menuStyle", "borderedButton", "mac"),
        ("navigationSplitViewStyle", "automatic balanced prominentDetail", "mac ios tv watch vision"),
        ("navigationViewStyle", "automatic", "mac ios tv watch vision"),
        ("navigationViewStyle", "columns", "mac ios vision"),
        ("navigationViewStyle", "stack", "ios tv watch vision"),
        ("pickerStyle", "automatic inline", "mac ios tv watch vision"),
        ("pickerStyle", "menu segmented", "mac ios tv vision"),
        ("pickerStyle", "navigationLink", "ios tv watch vision"),
        ("pickerStyle", "palette", "mac ios vision"),
        ("pickerStyle", "radioGroup", "mac"),
        ("pickerStyle", "wheel", "ios watch vision"),
        ("presentedWindowStyle", "automatic hiddenTitleBar plain titleBar", "mac"),
        ("presentedWindowToolbarStyle", "automatic expanded unified unifiedCompact", "mac"),
        ("progressViewStyle", "automatic circular linear", "mac ios tv watch vision"),
        ("tabViewStyle", "automatic", "mac ios tv watch vision"),
        ("tabViewStyle", "carousel verticalPage", "watch"),
        ("tabViewStyle", "grouped", "mac"),
        ("tabViewStyle", "page", "ios tv watch vision"),
        ("tabViewStyle", "sidebarAdaptable tabBarOnly", "mac ios tv vision"),
        ("textEditorStyle", "automatic plain", "mac ios vision"),
        ("textEditorStyle", "roundedBorder", "vision"),
        ("textFieldStyle", "automatic plain", "mac ios tv watch vision"),
        ("textFieldStyle", "roundedBorder", "mac ios vision"),
        ("textFieldStyle", "squareBorder", "mac"),
        ("toggleStyle", "automatic switch", "mac ios tv watch vision"),
        ("toggleStyle", "button", "mac ios watch vision"),
        ("toggleStyle", "checkbox", "mac"),
    ])
    func styleNames(modifier: String, names: String, platforms: String) {
        let registry = FyreElementRegistry.standard()
        for name in names.split(separator: " ") {
            #expect(
                registry.supportsModifierSignature("\(modifier)(.\(name))") == platforms.contains(Self.platform),
                "\(modifier)(.\(name))"
            )
        }
    }

    @Test("A style of a newer system exists from that version on")
    func newerStyleNames() {
        let registry = FyreElementRegistry.standard()
        var hasGlass = false
        if #available(iOS 26.0, macOS 26.0, tvOS 26.0, watchOS 26.0, visionOS 26.0, *) {
            hasGlass = Self.platform != "vision"
        }
        #expect(registry.supportsModifierSignature("buttonStyle(.glass)") == hasGlass)
        #expect(registry.supportsModifierSignature("buttonStyle(.glassProminent)") == hasGlass)

        var isNew = false
        if #available(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *) {
            isNew = true
        }
        #expect(registry.supportsModifierSignature("textFieldStyle(.bordered)") == isNew)
        #expect(registry.supportsModifierSignature("pickerStyle(.tabs)") == (isNew && Self.platform != "watch"))
    }

    /// What came with iOS 27.1 to 27.3, each form on the platforms that have it.
    @Test("A modifier of a later version takes the forms that SwiftUI has", arguments: [
        ("arrangementViewStyle(.automatic)", "27.1", "mac ios tv watch vision"),
        ("arrangementViewStyle(.split.axes(.vertical))", "27.1", "mac ios tv watch vision"),
        ("arrangementViewStyle(.overlay.axes([.horizontal, .vertical]))", "27.1", "mac ios tv watch vision"),
        ("arrangementViewStyle(SplitArrangementViewStyle().axes(.horizontal))", "27.1", "mac ios tv watch vision"),
        ("arrangementViewStyle(.automatic.axes(.vertical))", "27.1", ""),
        ("overlayArrangementEdge(.leading)", "27.1", "mac ios tv watch vision"),
        ("overlayArrangementEdge(.bottom)", "27.1", "mac ios tv watch vision"),
        ("overlayArrangementEdge(nil)", "27.1", "mac ios tv watch vision"),
        ("splitArrangementLayoutRatio(0.3)", "27.1", "mac ios tv watch vision"),
        ("splitArrangementLayoutRatio(nil)", "27.1", "mac ios tv watch vision"),
        ("splitArrangementLayoutRatio(idealHorizontal: 0.3, maxVertical: 0.5)", "27.1", "mac ios tv watch vision"),
        ("splitArrangementLayoutRatio(0.3, idealVertical: 0.5)", "27.1", ""),
        ("splitArrangementLayoutSize(minWidth: 100, idealHeight: 200)", "27.1", "mac ios tv watch vision"),
        ("splitArrangementFixedLayoutSize()", "27.1", "mac ios tv watch vision"),
        ("splitArrangementFixedLayoutSize(horizontal: true, vertical: false)", "27.1", "mac ios tv watch vision"),
        ("onHingeChange(hinged)", "27.1", "mac ios tv watch vision"),
        ("onHingeChange(isEnabled: false, action: hinged)", "27.1", "mac ios tv watch vision"),
        ("toolbarVerticalBehavior(.disabled)", "27.1", "mac ios tv watch vision"),
        ("toolbarVerticalCompressionBehavior(.automatic)", "27.1", "mac ios tv watch vision"),
        ("toolbarVerticalCompressionBehavior(.prefersTabBar)", "27.1", "ios"),
        ("toolbarVerticalCompressionBehavior(.prefersToolbarItems)", "27.1", "ios"),
        ("axisBehavior(.automatic)", "27.1", "mac ios tv watch vision"),
        ("axisBehavior(.horizontalOnly)", "27.1", "ios"),
        ("axisBehavior(.verticalPreferred)", "27.1", "ios"),
        ("toolbarTitleAlignment(.center)", "27.2", "ios"),
        ("toolbarContainerBehavior(.automatic)", "27.3", "mac ios tv watch vision"),
        ("toolbarContainerBehavior(.local)", "27.3", "ios"),
        ("scrollGestureAxisLock(.directional)", "27.3", "mac ios watch vision"),
        ("directTouchSystemGesturesDisabled()", "27.3", "mac"),
        ("directTouchSystemGesturesDisabled(false)", "27.3", "mac"),
    ])
    func laterModifiers(style: String, version: String, platforms: String) {
        let numbers = version.split(separator: ".").compactMap { Int($0) }
        let isNew = ProcessInfo.processInfo.isOperatingSystemAtLeast(
            OperatingSystemVersion(majorVersion: numbers[0], minorVersion: numbers[1], patchVersion: 0)
        )
        // An older Xcode cannot build what came later.
        #if compiler(>=6.4.4)
        let newest = "27.3"
        #elseif compiler(>=6.4.2)
        let newest = "27.2"
        #elseif canImport(SwiftUI, _version: 8.1)
        let newest = "27.1"
        #else
        let newest = "27.0"
        #endif
        #expect(
            FyreElementRegistry.standard().supportsModifierSignature(style)
                == (isNew && version <= newest && platforms.contains(Self.platform)),
            "\(style)"
        )
    }

    private static var platform: String {
        #if os(macOS)
        "mac"
        #elseif os(iOS)
        "ios"
        #elseif os(tvOS)
        "tv"
        #elseif os(watchOS)
        "watch"
        #else
        "vision"
        #endif
    }
}
