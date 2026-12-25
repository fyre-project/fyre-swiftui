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
    let selection: NodeAttributeReference<[String]>
    /// Whether the user can choose several photos, whatever the attribute holds.
    let allowsSeveral: Bool
    let maxSelectionCount: Int?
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
                "isPresented", "selection", "maxSelectionCount", "selectionBehavior", "matching", "preferredItemEncoding",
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
        self.isPresented = isPresented
        self.selection = selection
        // SwiftUI only has these two for several photos.
        allowsSeveral = syntax.argument(named: "maxSelectionCount") != nil || syntax.argument(named: "selectionBehavior") != nil
        maxSelectionCount = try syntax.parseOptionalArgument(named: "maxSelectionCount", modifier: modifier)
        if let maxSelectionCount, maxSelectionCount < 1 {
            throw ModifierParseError.invalidArgumentValue(
                modifier: modifier, argument: "maxSelectionCount", reason: "expected at least 1"
            )
        }
        selectionBehavior = try syntax.parseDefaultArgument(named: "selectionBehavior", default: .default, modifier: modifier)
        filter = try syntax.parseOptionalArgument(named: "matching", modifier: modifier)
        preferredItemEncoding = try syntax.parseDefaultArgument(
            named: "preferredItemEncoding", default: .automatic, modifier: modifier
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
    @State private var choice = PhotoChoice()

    var body: some View {
        if let element = target.element, element.allowsFileDialog(of: "photosPicker") {
            let selection = element.selection(of: modifier)
            let photosOfPage = element.photos(in: selection)
            FyreStylePresentation(isPresented: element.isPresented(modifier.isPresented)) { isPresented, _ in
                content.photosPicker(
                    isPresented: choice.presentation(of: modifier, isOpen: isPresented),
                    selection: choice.binding(for: element, modifier: modifier, photosOfPage: photosOfPage, isOpen: isPresented),
                    maxSelectionCount: selection.isList ? modifier.maxSelectionCount : 1,
                    selectionBehavior: modifier.selectionBehavior,
                    matching: modifier.filter,
                    preferredItemEncoding: modifier.preferredItemEncoding
                )
                .onEveryChange(of: isPresented.wrappedValue, initial: true) { _, isOpen in
                    choice.start(with: isOpen ? photosOfPage : nil)
                }
                .onDisappear {
                    // The page also disappears when the picker covers all of it.
                    if !element.isOnPage { choice.start(with: nil) }
                }
            }
        } else {
            content
        }
    }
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
    func presentation(of modifier: PhotosPickerModifier, isOpen: Binding<Bool>) -> Binding<Bool> {
        Binding {
            isOpen.wrappedValue
        } set: { newValue in
            // After "Add", SwiftUI says what is selected, and then that the picker closes. After "Cancel", it only says the
            // second.
            let isCancel = !self.hasChosen && !modifier.isContinuous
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
        for element: FyreTransferElement, modifier: PhotosPickerModifier, photosOfPage: [PhotosPickerItem], isOpen: Binding<Bool>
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
                await element.choose(photos, with: modifier)
                guard !Task.isCancelled else { return }
                self.loading = nil
                if self.isClosing { isOpen.wrappedValue = false }
            }
        }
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
    fileprivate var isOnPage: Bool { session.store.node(for: node.id) === node }

    /// Which photos the attribute of the element names.
    func selection(of modifier: PhotosPickerModifier) -> FyrePhotoSelection {
        FyrePhotoSelection(modifier.selection.text(on: node) ?? "", isList: modifier.allowsSeveral)
    }

    func photos(in selection: FyrePhotoSelection) -> [PhotosPickerItem] {
        selection.ids.compactMap(files.photo(withID:))
    }

    /// Loads what the user has chosen, and tells the page what its attribute should be now.
    func choose(_ photos: [PhotosPickerItem], with modifier: PhotosPickerModifier) async {
        let records = await files.add(photos)
        guard !Task.isCancelled else { return }
        let old = selection(of: modifier)
        let new = records.map { FyrePhotoSelection(ids: $0.map(\.id), isList: old.isList) } ?? old
        guard let json = try? FyrePageJSON.text(new) else { return }
        let isNews = modifier.selection.isNews(json: json, isInAttribute: new == old, for: node)
        guard isNews || records == nil else { return }
        send(
            FyreTransferDetail(
                files: records ?? [], attribute: modifier.selection.attributeName, value: new, success: records != nil
            ),
            as: "change"
        )
    }
}
#endif
