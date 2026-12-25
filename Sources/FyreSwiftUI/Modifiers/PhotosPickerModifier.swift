#if !os(tvOS)
import PhotosUI
import SwiftUI
import FyreBridge

/// Lets the user choose photos, and gives them to the page with a `change` event. It needs `fyre.filePicker`.
///
/// A page writes `photosPicker(isPresented: attr(choosing), selection: attr(photo), matching: .images)`. The attribute
/// holds the `id` of the photo. If it holds a list, such as `[]`, the user can choose several. What the page writes into it
/// while the picker is open counts the next time that it opens. The picker stays open until the photos have loaded, so the page
/// hears `change` before `dismiss`.
public struct PhotosPickerModifier: Sendable {
    let isPresented: NodeAttributeReference<Bool>
    let arguments: PhotosPickerArguments
}

/// What SwiftUI's picker of photos takes: the arguments of `photosPicker`, or the attributes of `<PhotosPicker>`.
struct PhotosPickerArguments: Sendable {
    let selection: NodeAttributeReference<[String]>
    /// Whether the user can choose several photos, whatever the attribute holds.
    let allowsSeveral: Bool
    let maxSelectionCount: Int?
    /// SwiftUI takes it in place of `maxSelectionCount`.
    let selectionRange: PhotosPickerSelectionRange?
    let selectionBehavior: PhotosPickerSelectionBehavior
    let filter: PHPickerFilter?
    let preferredItemEncoding: PhotosPickerItem.EncodingDisambiguationPolicy

    /// Whether each tap on a photo counts at once. Then there is no "Cancel".
    var isContinuous: Bool {
        #if os(watchOS)
        false
        #else
        selectionBehavior == .continuous || selectionBehavior == .continuousAndOrdered
        #endif
    }
}

extension PhotosPickerModifier: RuntimeViewModifier {
    public static var baseName: String { "photosPicker" }
    public static var attributeReferences: [String] { ["isPresented", "selection"] }

    public init(syntax: ModifierCall) throws {
        let modifier = "PhotosPickerModifier"
        try syntax.validateArguments(
            allowedLabels: [
                "isPresented", "selection", "maxSelectionCount", "selectionRange", "selectionBehavior", "matching",
                "preferredItemEncoding",
            ],
            maxUnlabeled: 0,
            modifier: modifier
        )
        guard let isPresented = syntax.argument(named: "isPresented").flatMap({ NodeAttributeReference<Bool>(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "isPresented")
        }
        guard let selection = syntax.argument(named: "selection").flatMap({ NodeAttributeReference<[String]>(syntax: $0.expression) }) else {
            throw ModifierParseError.missingRequiredArgument(modifier: modifier, argument: "selection")
        }
        let maxSelectionCount: Int? = try syntax.parseOptionalArgument(named: "maxSelectionCount", modifier: modifier)
        if let maxSelectionCount, maxSelectionCount < 1 {
            throw ModifierParseError.invalidArgumentValue(
                modifier: modifier, argument: "maxSelectionCount", reason: "expected at least 1"
            )
        }
        let selectionRange: PhotosPickerSelectionRange? = try syntax.parseOptionalArgument(
            named: "selectionRange", modifier: modifier
        )
        if selectionRange != nil, syntax.argument(named: "maxSelectionCount") != nil {
            throw ModifierParseError.invalidArgumentValue(
                modifier: modifier, argument: "selectionRange", reason: "SwiftUI takes it in place of maxSelectionCount"
            )
        }
        if selectionRange != nil, !PhotosPickerSelectionRange.isAvailable {
            throw ModifierParseError.invalidArgumentValue(
                modifier: modifier, argument: "selectionRange", reason: "needs iOS, macOS or visionOS 27.3"
            )
        }
        self.isPresented = isPresented
        // SwiftUI only has these three for several photos.
        let onlyForSeveral = ["maxSelectionCount", "selectionRange", "selectionBehavior"]
        arguments = PhotosPickerArguments(
            selection: selection,
            allowsSeveral: onlyForSeveral.contains { syntax.argument(named: $0) != nil },
            maxSelectionCount: maxSelectionCount,
            selectionRange: selectionRange,
            selectionBehavior: try syntax.parseDefaultArgument(named: "selectionBehavior", default: .default, modifier: modifier),
            filter: try syntax.parseOptionalArgument(named: "matching", modifier: modifier),
            preferredItemEncoding: try syntax.parseDefaultArgument(
                named: "preferredItemEncoding", default: .automatic, modifier: modifier
            )
        )
    }

    public func body(content: Content) -> some View {
        PhotosPickerModifierBody(modifier: self, content: content)
    }
}

private struct PhotosPickerModifierBody<Content: View>: View {
    let modifier: PhotosPickerModifier
    let content: Content

    private let target = FyreTransferTarget()

    var body: some View {
        if let element = target.element, element.allowsFileDialog(of: "photosPicker") {
            FyreStylePresentation(isPresented: element.isPresented(modifier.isPresented)) { isPresented, _ in
                content.modifier(
                    PhotosPickerPresentation(arguments: modifier.arguments, element: element, isPresented: isPresented)
                )
            }
        } else {
            content
        }
    }
}

/// SwiftUI's picker in front of the page. The modifier `photosPicker` and the button of `<PhotosPicker>` open it.
struct PhotosPickerPresentation: ViewModifier {
    let arguments: PhotosPickerArguments
    let element: FyreTransferElement
    let isPresented: Binding<Bool>

    @State private var choice = PhotoChoice()

    func body(content: Content) -> some View {
        let selection = element.selection(of: arguments)
        let photosOfPage = element.photos(in: selection)
        picker(
            content,
            isPresented: choice.presentation(of: arguments, isOpen: isPresented),
            selection: choice.binding(for: element, arguments: arguments, photosOfPage: photosOfPage, isOpen: isPresented),
            isList: selection.isList
        )
        .onEveryChange(of: isPresented.wrappedValue, initial: true) { _, isOpen in
            choice.start(with: isOpen ? photosOfPage : nil)
        }
        .onDisappear {
            // The page also disappears when the picker covers all of it.
            if !element.isOnPage { choice.start(with: nil) }
        }
    }

    @ViewBuilder
    private func picker(
        _ content: Content, isPresented: Binding<Bool>, selection: Binding<[PhotosPickerItem]>, isList: Bool
    ) -> some View {
        #if compiler(>=6.4.4) && !os(watchOS)
        if #available(iOS 27.3, macOS 27.3, visionOS 27.3, *) {
            switch arguments.selectionRange {
            case .closed(let range)?: picker(content, isPresented, selection, range: range)
            case .from(let range)?: picker(content, isPresented, selection, range: range)
            case .through(let range)?: picker(content, isPresented, selection, range: range)
            case nil: counted(content, isPresented, selection, isList: isList)
            }
        } else {
            counted(content, isPresented, selection, isList: isList)
        }
        #else
        counted(content, isPresented, selection, isList: isList)
        #endif
    }

    private func counted(
        _ content: Content, _ isPresented: Binding<Bool>, _ selection: Binding<[PhotosPickerItem]>, isList: Bool
    ) -> some View {
        content.photosPicker(
            isPresented: isPresented,
            selection: selection,
            maxSelectionCount: isList ? arguments.maxSelectionCount : 1,
            selectionBehavior: arguments.selectionBehavior,
            matching: arguments.filter,
            preferredItemEncoding: arguments.preferredItemEncoding
        )
    }

    #if compiler(>=6.4.4) && !os(watchOS)
    @available(iOS 27.3, macOS 27.3, visionOS 27.3, *)
    private func picker(
        _ content: Content, _ isPresented: Binding<Bool>, _ selection: Binding<[PhotosPickerItem]>,
        range: some RangeExpression<Int>
    ) -> some View {
        content.photosPicker(
            isPresented: isPresented,
            selection: selection,
            selectionRange: range,
            selectionBehavior: arguments.selectionBehavior,
            matching: arguments.filter,
            preferredItemEncoding: arguments.preferredItemEncoding
        )
    }
    #endif
}

/// What the user chooses in the picker, each time that it opens.
///
/// The picker stays open until the photos are there, as in a browser. Otherwise, the user could send a form that does not have
/// them yet, and nobody would notice.
@MainActor
@Observable
final class PhotoChoice {
    @ObservationIgnored private let _$observationRegistrar = FyreObservationRegistrar()

    /// What is selected in the open picker. A page often answers late. If its answer changed the open picker, SwiftUI would
    /// drop what the user has tapped since, or close the picker.
    private var selected: [PhotosPickerItem]?
    @ObservationIgnored
    private(set) var loading: Task<Void, Never>? {
        didSet { files?.choice = loading }
    }
    /// Where the photos load.
    @ObservationIgnored
    private weak var files: FyrePageFiles?
    /// Whether SwiftUI has said which photos the user has chosen, and will say next that the picker closes.
    @ObservationIgnored
    private var hasChosen = false
    /// Whether the picker closes as soon as the photos are there.
    @ObservationIgnored
    private var isClosing = false

    /// Begins with the photos of the page when the picker opens, and with `nil` when it closes.
    func start(with photos: [PhotosPickerItem]?) {
        // The page can appear again while the picker is open.
        if photos != nil, selected != nil { return }
        stopLoading()
        hasChosen = false
        selected = photos
    }

    /// Whether the picker is open. When the user has chosen photos, it waits for them.
    func presentation(of arguments: PhotosPickerArguments, isOpen: Binding<Bool>) -> Binding<Bool> {
        Binding {
            isOpen.wrappedValue
        } set: { newValue in
            // After "Add", SwiftUI says what is selected, and then that the picker closes. After "Cancel", it only says the
            // second.
            let isCancel = !self.hasChosen && !arguments.isContinuous
            self.hasChosen = false
            if !newValue, self.loading != nil, !isCancel {
                self.isClosing = true
            } else {
                if !newValue { self.stopLoading() }
                isOpen.wrappedValue = newValue
            }
        }
    }

    /// What SwiftUI's picker shows as selected. What the user chooses there is loaded, and then the page hears of it.
    func binding(
        for element: FyreTransferElement, arguments: PhotosPickerArguments, photosOfPage: [PhotosPickerItem], isOpen: Binding<Bool>
    ) -> Binding<[PhotosPickerItem]> {
        Binding {
            self.selected ?? photosOfPage
        } set: { photos in
            self.hasChosen = true
            let old = self.selected ?? photosOfPage
            // With `.continuous`, SwiftUI also writes what is there already, and once more after the picker has closed.
            guard isOpen.wrappedValue, photos != old else { return }
            self.selected = photos
            self.files = element.files
            element.files.stopLoading(Array(Set(old).subtracting(photos)))
            self.loading?.cancel()
            self.loading = Task {
                await element.choose(photos, with: arguments)
                guard !Task.isCancelled else { return }
                self.loading = nil
                if self.isClosing { isOpen.wrappedValue = false }
            }
        }
    }

    /// The picker stands in the page, and the page has named other photos. Then the picker shows those.
    func follow() {
        if loading == nil { selected = nil }
    }

    /// Nobody waits for the photos any more. The page hears nothing of them.
    private func stopLoading() {
        isClosing = false
        loading?.cancel()
        loading = nil
        // If one photo could not be loaded, others can still be on their way.
        files?.stopLoading(selected ?? [])
    }
}

extension FyreTransferElement {
    var isOnPage: Bool { session.store.node(for: node.id) === node }

    /// Which photos the attribute of the element names.
    func selection(of arguments: PhotosPickerArguments) -> FyrePhotoSelection {
        FyrePhotoSelection(arguments.selection.text(on: node) ?? "", isList: arguments.allowsSeveral)
    }

    func photos(in selection: FyrePhotoSelection) -> [PhotosPickerItem] {
        selection.ids.compactMap(files.photo(withID:))
    }

    /// Loads what the user has chosen, and tells the page what its attribute should be now.
    func choose(_ photos: [PhotosPickerItem], with arguments: PhotosPickerArguments) async {
        let records = await files.add(photos)
        guard !Task.isCancelled else { return }
        let old = selection(of: arguments)
        let new = records.map { FyrePhotoSelection(ids: $0.map(\.id), isList: old.isList) } ?? old
        guard let json = try? FyrePageJSON.text(new) else { return }
        let isNews = arguments.selection.isNews(json: json, isInAttribute: new == old, for: node)
        guard isNews || records == nil else { return }
        send(
            FyreTransferDetail(
                files: records ?? [], attribute: arguments.selection.attributeName, value: new, success: records != nil
            ),
            as: "change"
        )
    }
}
#endif
