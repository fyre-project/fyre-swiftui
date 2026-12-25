#if !os(tvOS)
import PhotosUI
import SwiftUI
import FyreBridge

/// Lets the user choose photos, and gives them to the page with a `change` event. It needs `fyre.filePicker`.
///
/// A page writes `photosPicker(isPresented: attr(choosing), selection: attr(photo), matching: .images)`. The attribute
/// holds the `id` of the photo. If it holds a list, such as `[]`, the user can choose several. What the page writes into it
/// while the picker is open counts the next time that it opens.
public struct PhotosPickerModifier: Sendable {
    let isPresented: NodeAttributeReference<Bool>
    let selection: NodeAttributeReference<[String]>
    /// Whether the user can choose several photos, whatever the attribute holds.
    let allowsSeveral: Bool
    let maxSelectionCount: Int?
    let selectionBehavior: PhotosPickerSelectionBehavior
    let filter: PHPickerFilter?
    let preferredItemEncoding: PhotosPickerItem.EncodingDisambiguationPolicy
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
                    isPresented: isPresented,
                    selection: choice.binding(for: element, modifier: modifier, photosOfPage: photosOfPage, isOpen: isPresented),
                    maxSelectionCount: selection.isList ? modifier.maxSelectionCount : 1,
                    selectionBehavior: modifier.selectionBehavior,
                    matching: modifier.filter,
                    preferredItemEncoding: modifier.preferredItemEncoding
                )
                .onEveryChange(of: isPresented.wrappedValue, initial: true) { _, isOpen in
                    choice.start(with: isOpen ? photosOfPage : nil)
                }
            }
        } else {
            content
        }
    }
}

/// What the user chooses in the picker, each time that it opens.
@MainActor
@Observable
final class PhotoChoice {
    @ObservationIgnored private let _$observationRegistrar = FyreObservationRegistrar()

    /// What is selected in the open picker. A page often answers late. If its answer changed the open picker, SwiftUI would
    /// drop what the user has tapped since, or close the picker.
    private var selected: [PhotosPickerItem]?
    @ObservationIgnored
    private(set) var loading: Task<Void, Never>?

    /// Begins with the photos of the page when the picker opens, and with `nil` when it closes.
    func start(with photos: [PhotosPickerItem]?) {
        selected = photos
    }

    /// What SwiftUI's picker shows as selected. What the user chooses there is loaded, and then the page hears of it.
    func binding(
        for element: FyreTransferElement, modifier: PhotosPickerModifier, photosOfPage: [PhotosPickerItem], isOpen: Binding<Bool>
    ) -> Binding<[PhotosPickerItem]> {
        Binding {
            self.selected ?? photosOfPage
        } set: { photos in
            // With `.continuous`, SwiftUI also writes what is there already: the same photos once more when the picker closes,
            // and then those of the page.
            guard photos != self.selected ?? photosOfPage else { return }
            if isOpen.wrappedValue { self.selected = photos }
            self.loading?.cancel()
            self.loading = Task { await element.choose(photos, with: modifier) }
        }
    }
}

extension FyreTransferElement {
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
