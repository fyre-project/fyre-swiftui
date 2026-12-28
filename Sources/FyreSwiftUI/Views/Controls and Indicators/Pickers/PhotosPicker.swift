#if !os(tvOS)
import PhotosUI
import SwiftUI
import FyreBridge

/// `<PhotosPicker>`, the button that opens SwiftUI's picker of photos. It gives the page what the user chooses, as the
/// modifier `photosPicker` does on a button. With `photosPickerStyle(.inline)` or `.compact`, the picker stands in the page.
///
/// ## Attributes
/// The arguments of SwiftUI: `selection`, `maxSelectionCount`, `selectionRange:min` and `selectionRange:max`, `selectionBehavior`,
/// `matching`, such as `images` or `images,videos`, and `preferredItemEncoding`. The children are the label.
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
    /// The filters that `matching` can say, on any system.
    private static let filterNames = [
        "images", "videos", "livePhotos", "depthEffectPhotos", "bursts", "panoramas", "screenshots", "screenRecordings", "cinematicVideos",
        "slomoVideos", "timelapseVideos", "spatialMedia", "landscapeAspectRatio", "portraitAspectRatio",
    ]
    private static let filtersHere = filterNames.filter { filters($0) != nil }.listed

    private static func filters(_ text: String) -> [PHPickerFilter]? {
        let words = text.words, filters = words.compactMap { PHPickerFilter(syntax: .member(name: $0)) }
        return filters.count == words.count ? filters : nil
    }

    @MainActor
    static func filters(of node: FyreNode, session: FyreTabSession?) -> [PHPickerFilter]? {
        node.attributeValue(
            for: "matching", expected: "photo filters: \(filtersHere)", wordsOfSomeSystems: filterNames, session: session, parse: filters
        )
    }

    @MainActor
    static func selectionBehavior(of node: FyreNode, session: FyreTabSession?) -> PhotosPickerSelectionBehavior? {
        #if os(watchOS)
        let expected = "default or ordered"
        #else
        let expected = "default, ordered, continuous or continuousAndOrdered"
        #endif
        return node.value(
            for: "selectionBehavior", expected: expected, wordsOfSomeSystems: ["continuous", "continuousAndOrdered"], session: session
        )
    }

    /// The attributes of `<PhotosPicker>`. A wrong one is reported, and left out.
    @MainActor
    init(attributesOf element: FyreTransferElement) {
        let node = element.node, session = element.session
        let count = node.attributeValue(for: "maxSelectionCount", expected: "a number of at least 1", session: session) { text in
            Int(text).flatMap { $0 >= 1 ? $0 : nil }
        }
        func end(_ name: String, from lowest: Int) -> Int? {
            guard PhotosPickerSelectionRange.isAvailable else { return nil }
            let expected = "a number of at least \(lowest), without maxSelectionCount"
            return node.attributeValue(for: "selectionRange:\(name)", expected: expected, session: session) { text in
                guard count == nil else { return nil }
                return Int(text).flatMap { $0 >= lowest ? $0 : nil }
            }
        }
        node.reportUnknown("selectionRange", instead: "selectionRange:min and selectionRange:max", session: session)
        let fewest = end("min", from: 0)
        // It has to leave a photo to choose.
        let range = PhotosPickerSelectionRange(from: fewest, through: end("max", from: max(fewest ?? 1, 1)))
        let behavior = Self.selectionBehavior(of: node, session: session)
        let filters = Self.filters(of: node, session: session)

        self.init(
            selection: NodeAttributeReference(attributeName: "selection"),
            allowsSeveral: count != nil || range != nil || behavior != nil,
            maxSelectionCount: count,
            selectionRange: range,
            selectionBehavior: behavior ?? .default,
            filter: filters.flatMap(PHPickerFilter.init(anyOf:)),
            preferredItemEncoding: node.value(for: "preferredItemEncoding", expected: "automatic, current or compatible", session: session) ?? .automatic
        )
    }
}
#endif
