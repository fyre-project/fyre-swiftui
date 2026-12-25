#if os(macOS) || os(iOS)
import SwiftUI
import FyreBridge
import FyreCraneMock
import FyreSwiftUI

/// The client has a type of its own for each of these names, for example for the `<Button>` of a page. An app never sees them: if one
/// became public, the name in the app could mean both, and this file would not compile.
@available(iOS 27.1, macOS 27.1, *)
private enum NamesOfSwiftUI {
    typealias _AnyNavigationTransition = AnyNavigationTransition
    typealias _AnyScrollTargetBehavior = AnyScrollTargetBehavior
    typealias _ArrangementView = ArrangementView
    typealias _AsyncImage = AsyncImage
    typealias _Button = Button
    typealias _ColorPicker = ColorPicker
    typealias _ContentUnavailableView = ContentUnavailableView
    typealias _ControlGroup = ControlGroup
    typealias _DatePicker = DatePicker
    typealias _DisclosureGroup = DisclosureGroup
    typealias _Form = Form
    typealias _Gauge = Gauge
    typealias _GlassEffectContainer = GlassEffectContainer
    typealias _Grid = Grid
    typealias _GridRow = GridRow
    typealias _Group = Group
    typealias _GroupBox = GroupBox
    typealias _HStack = HStack
    typealias _Label = Label
    typealias _LabeledContent = LabeledContent
    typealias _LazyHGrid = LazyHGrid
    typealias _LazyHStack = LazyHStack
    typealias _LazyVGrid = LazyVGrid
    typealias _LazyVStack = LazyVStack
    typealias _Link = Link
    typealias _List = List
    typealias _Menu = Menu
    typealias _NavigationLink = NavigationLink
    typealias _NavigationSplitView = NavigationSplitView
    typealias _NavigationStack = NavigationStack
    typealias _PasteButton = PasteButton
    typealias _Picker = Picker
    typealias _ProgressView = ProgressView
    typealias _ScrollView = ScrollView
    typealias _Section = Section
    typealias _SecureField = SecureField
    typealias _ShapeView = ShapeView
    typealias _ShareLink = ShareLink
    typealias _Slider = Slider
    typealias _Spacer = Spacer
    typealias _Stepper = Stepper
    typealias _TabView = TabView
    typealias _Table = Table
    typealias _TextEditor = TextEditor
    typealias _TextField = TextField
    typealias _Toggle = Toggle
    typealias _ToolbarItem = ToolbarItem
    typealias _ToolbarItemGroup = ToolbarItemGroup
    typealias _ToolbarSpacer = ToolbarSpacer
    typealias _ToolbarTitleMenu = ToolbarTitleMenu
    typealias _VStack = VStack
    typealias _ViewThatFits = ViewThatFits
    typealias _ZStack = ZStack
    #if os(macOS)
    typealias _HSplitView = HSplitView
    typealias _HelpLink = HelpLink
    typealias _SettingsLink = SettingsLink
    typealias _VSplitView = VSplitView
    #else
    typealias _EditButton = EditButton
    typealias _MultiDatePicker = MultiDatePicker
    #endif
}
#endif
