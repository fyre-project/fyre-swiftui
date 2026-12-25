#if !os(tvOS)
import PhotosUI
import SwiftUI
import FyreBridge

/// `<PhotosPicker>`, the button that opens SwiftUI's picker of photos. It gives the page what the user chooses, as the
/// modifier `photosPicker` does on a button. With `photosPickerStyle(.inline)` or `.compact`, the picker stands in the page.
///
/// ## Attributes
/// The arguments of SwiftUI: `selection`, `maxSelectionCount`, `selectionRange`, `selectionBehavior`, `matching` and
/// `preferredItemEncoding`. The children are the label.
struct PhotosPickerView: View {
    let node: FyreNode

    private let target = FyreTransferTarget()
    @State private var isOpen = false
    #if !os(watchOS)
    @Environment(\.fyrePhotosPickerStyle) private var style
    #endif

    var body: some View {
        if let element = target.element(for: node), element.allowsFileDialog(of: "<PhotosPicker>") {
            picker(for: element, PhotosPickerArguments(attributesOf: element))
        } else {
            button {}
        }
    }

    @ViewBuilder
    private func picker(for element: FyreTransferElement, _ arguments: PhotosPickerArguments) -> some View {
        #if os(watchOS)
        sheet(for: element, arguments)
        #else
        if style == .inline || style == .compact {
            PhotosPickerInPage(element: element, arguments: arguments, label: label)
        } else {
            sheet(for: element, arguments)
        }
        #endif
    }

    private func sheet(for element: FyreTransferElement, _ arguments: PhotosPickerArguments) -> some View {
        button { isOpen = true }
            .modifier(PhotosPickerPresentation(arguments: arguments, element: element, isPresented: $isOpen))
    }

    private func button(action: @escaping @MainActor () -> Void) -> some View {
        SwiftUI.Button {
            if !FyreControlHelpers.isDisabled(node) { action() }
        } label: {
            label
        }
    }

    private var label: ControlLabel {
        ControlLabel(children: node.disambiguatedRenderableNonTemplateChildren())
    }
}

#if !os(watchOS)
/// SwiftUI's picker inside of the page. It tells the page each time that the user has chosen something.
private struct PhotosPickerInPage: View {
    let element: FyreTransferElement
    let arguments: PhotosPickerArguments
    let label: ControlLabel

    @State private var choice = PhotoChoice()

    var body: some View {
        let selection = element.selection(of: arguments)
        // This picker is always open.
        let photos = choice.binding(
            for: element, arguments: arguments, photosOfPage: element.photos(in: selection), isOpen: .constant(true)
        )
        picker(photos, isList: selection.isList)
            .onEveryChange(of: selection) { _, _ in choice.follow() }
            .onDisappear {
                if !element.isOnPage { choice.start(with: nil) }
            }
    }

    @ViewBuilder
    private func picker(_ photos: Binding<[PhotosPickerItem]>, isList: Bool) -> some View {
        #if compiler(>=6.4.4)
        if #available(iOS 27.3, macOS 27.3, visionOS 27.3, *) {
            switch arguments.selectionRange {
            case .closed(let range)?: picker(photos, range: range)
            case .from(let range)?: picker(photos, range: range)
            case .through(let range)?: picker(photos, range: range)
            case nil: counted(photos, isList: isList)
            }
        } else {
            counted(photos, isList: isList)
        }
        #else
        counted(photos, isList: isList)
        #endif
    }

    private func counted(_ photos: Binding<[PhotosPickerItem]>, isList: Bool) -> some View {
        // SwiftUI may run the closure for the label anywhere.
        let label = self.label
        return PhotosPicker(
            selection: photos,
            maxSelectionCount: isList ? arguments.maxSelectionCount : 1,
            selectionBehavior: arguments.selectionBehavior,
            matching: arguments.filter,
            preferredItemEncoding: arguments.preferredItemEncoding
        ) {
            label
        }
    }

    #if compiler(>=6.4.4)
    @available(iOS 27.3, macOS 27.3, visionOS 27.3, *)
    private func picker(_ photos: Binding<[PhotosPickerItem]>, range: some RangeExpression<Int>) -> some View {
        let label = self.label
        return PhotosPicker(
            selection: photos,
            selectionRange: range,
            selectionBehavior: arguments.selectionBehavior,
            matching: arguments.filter,
            preferredItemEncoding: arguments.preferredItemEncoding
        ) {
            label
        }
    }
    #endif
}
#endif

extension PhotosPickerArguments {
    /// The attributes of `<PhotosPicker>`, written as the arguments of SwiftUI. A wrong one is reported, and left out.
    @MainActor
    init(attributesOf element: FyreTransferElement) {
        let node = element.node
        let session = element.session
        func value<Value: SyntaxConvertible>(_ name: String, _ expected: String) -> Value? {
            node.syntaxValue(for: name, expected: expected, session: session)
        }
        // `nil` is also a number here: then there is no limit.
        let count: Int?? = node.attributeValue(
            for: "maxSelectionCount", expected: "a number of at least 1, or nil", session: session
        ) { text -> Int?? in
            if text == "nil" { return .some(nil) }
            guard let number = Int(text), number >= 1 else { return nil }
            return number
        }
        let range: PhotosPickerSelectionRange? = node.attributeValue(
            for: "selectionRange",
            expected: "a range such as 1...3, without maxSelectionCount, on iOS, macOS or visionOS 27.3",
            session: session
        ) { text in
            guard count == nil, PhotosPickerSelectionRange.isAvailable else { return nil }
            return ModifierSyntaxParser.parseExpression(text).flatMap { PhotosPickerSelectionRange(syntax: $0) }
        }
        let behavior: PhotosPickerSelectionBehavior? = value(
            "selectionBehavior", "default, ordered, continuous or continuousAndOrdered"
        )
        let hasNoFilter = node.attributeValue(for: "matching") == "nil"

        self.init(
            selection: NodeAttributeReference(attributeName: "selection"),
            allowsSeveral: count != nil || range != nil || behavior != nil,
            maxSelectionCount: count ?? nil,
            selectionRange: range,
            selectionBehavior: behavior ?? .default,
            filter: hasNoFilter ? nil : value("matching", "a photo filter such as images"),
            preferredItemEncoding: value("preferredItemEncoding", "automatic, current or compatible") ?? .automatic
        )
    }
}
#endif
