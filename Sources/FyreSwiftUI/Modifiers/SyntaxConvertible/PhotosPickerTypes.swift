#if !os(tvOS)
import PhotosUI
import SwiftUI

extension PhotosPickerSelectionBehavior: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBase: "PhotosPickerSelectionBehavior") {
        case "default": self = .default
        case "ordered": self = .ordered
        #if !os(watchOS)
        case "continuous": self = .continuous
        case "continuousAndOrdered": self = .continuousAndOrdered
        #endif
        default: return nil
        }
    }
}

extension PhotosPickerItem.EncodingDisambiguationPolicy: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBase: "PhotosPickerItem.EncodingDisambiguationPolicy") {
        case "automatic": self = .automatic
        case "current": self = .current
        case "compatible": self = .compatible
        default: return nil
        }
    }
}

/// The `selectionRange` of the picker, such as `2...5`, `...3` or `2...`: the fewest and the most photos that the user can
/// choose. SwiftUI has it from version 27.3 of the system, but not on a watch.
enum PhotosPickerSelectionRange: Sendable {
    case closed(ClosedRange<Int>)
    case from(PartialRangeFrom<Int>)
    case through(PartialRangeThrough<Int>)

    static var isAvailable: Bool {
        #if compiler(>=6.4.4) && !os(watchOS)
        if #available(iOS 27.3, macOS 27.3, visionOS 27.3, *) { return true }
        #endif
        return false
    }
}

extension PhotosPickerSelectionRange {
    /// `nil` without both ends.
    init?(from first: Int?, through last: Int?) {
        switch (first, last) {
        case (let first?, let last?): self = .closed(first...last)
        case (let first?, nil): self = .from(first...)
        case (nil, let last?): self = .through(...last)
        case (nil, nil): return nil
        }
    }
}

extension PhotosPickerSelectionRange: SyntaxConvertible {
    /// A range as in Swift, where `..<5` ends at 4. It has to leave a photo to choose.
    init?(syntax: ModifierExpr) {
        func count(_ expression: ModifierExpr) -> Int? {
            Int(syntax: expression).flatMap { $0 >= 0 ? $0 : nil }
        }
        func most(_ operation: String, _ expression: ModifierExpr) -> Int? {
            guard let end = count(expression) else { return nil }
            let last = operation == "..<" ? end - 1 : end
            return last >= 1 ? last : nil
        }
        switch syntax {
        case .postfix(let start, "..."):
            guard let start = count(start) else { return nil }
            self = .from(start...)
        case .prefix(let operation, let end) where operation == "..." || operation == "..<":
            guard let end = most(operation, end) else { return nil }
            self = .through(...end)
        case .infix(let start, let operation, let end) where operation == "..." || operation == "..<":
            guard let start = count(start), let end = most(operation, end), start <= end else { return nil }
            self = .closed(start...end)
        default:
            return nil
        }
    }
}

extension PHPickerFilter {
    /// A photo that one of the filters takes. PhotosUI ends the app if there is none.
    init?(anyOf filters: [PHPickerFilter]) {
        guard let first = filters.first else { return nil }
        #if os(watchOS)
        self = first
        #else
        self = filters.count == 1 ? first : .any(of: filters)
        #endif
    }
}

extension PHPickerFilter: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBase: "PHPickerFilter") {
        case "images": self = .images
        #if !os(watchOS)
        case "videos": self = .videos
        case "livePhotos": self = .livePhotos
        case "depthEffectPhotos": self = .depthEffectPhotos
        case "bursts": self = .bursts
        case "panoramas": self = .panoramas
        case "screenshots": self = .screenshots
        case "screenRecordings": self = .screenRecordings
        case "cinematicVideos": self = .cinematicVideos
        case "slomoVideos": self = .slomoVideos
        case "timelapseVideos": self = .timelapseVideos
        case "spatialMedia": self = .spatialMedia
        case let ratio? where ["landscapeAspectRatio", "portraitAspectRatio"].contains(ratio):
            #if compiler(>=6.4.4)
            guard #available(iOS 27.3, macOS 27.3, visionOS 27.3, *) else { return nil }
            self = ratio == "landscapeAspectRatio" ? .landscapeAspectRatio : .portraitAspectRatio
            #else
            return nil
            #endif
        case nil:
            guard let call = syntax.callValue, call.arguments.count == 1, let argument = call.arguments.first else { return nil }
            // PhotosUI ends the app if a list is empty.
            let filters = [PHPickerFilter](syntax: argument.expression).flatMap { $0.isEmpty ? nil : $0 }
            let filter: PHPickerFilter? = switch (call.callee.memberName(allowingBase: "PHPickerFilter"), argument.label) {
            case ("any", "of"): filters.map(PHPickerFilter.any(of:))
            case ("all", "of"): filters.map(PHPickerFilter.all(of:))
            case ("not", nil): PHPickerFilter(syntax: argument.expression).map(PHPickerFilter.not)
            case ("playbackStyle", nil): PHAsset.PlaybackStyle(syntax: argument.expression).map(PHPickerFilter.playbackStyle)
            default: nil
            }
            guard let filter else { return nil }
            self = filter
        #endif
        default: return nil
        }
    }
}

#if !os(watchOS)
/// Without `unsupported`, for which PhotosUI ends the app.
extension PHAsset.PlaybackStyle: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBase: "PHAsset.PlaybackStyle") {
        case "image": self = .image
        case "imageAnimated": self = .imageAnimated
        case "livePhoto": self = .livePhoto
        case "video": self = .video
        case "videoLooping": self = .videoLooping
        default: return nil
        }
    }
}

extension PhotosPickerStyle: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBase: "PhotosPickerStyle") {
        case "presentation": self = .presentation
        case "inline": self = .inline
        case "compact": self = .compact
        default: return nil
        }
    }
}

extension PHPickerCapabilities: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        self.init(syntax: syntax, base: "PHPickerCapabilities") { name in
            switch name {
            case "search": return .search
            case "stagingArea": return .stagingArea
            case "collectionNavigation": return .collectionNavigation
            case "selectionActions": return .selectionActions
            case "sensitivityAnalysisIntervention": return .sensitivityAnalysisIntervention
            default: break
            }
            #if compiler(>=6.4.4)
            if #available(iOS 27.3, macOS 27.3, visionOS 27.3, *) {
                switch name {
                case "automaticInteractiveDismissal": return .automaticInteractiveDismissal
                case "automaticPreferredContentSize": return .automaticPreferredContentSize
                case "sidebar": return .sidebar
                default: break
                }
            }
            #endif
            return nil
        }
    }
}

@available(iOS 27.0, macOS 27.0, visionOS 27.0, *)
extension PHPickerMetadataOptions: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        self.init(syntax: syntax, base: "PHPickerMetadataOptions") { name in
            switch name {
            case "removeLocation": return .removeLocation
            case "removeCaptions": return .removeCaptions
            case "removeKeywords":
                #if compiler(>=6.4.4)
                return .removeKeywords
                #else
                // It is there since OS 27.0 (1 << 3 in PHPicker.h), while the SDK of Xcode 27.0 does not name it yet.
                return PHPickerMetadataOptions(rawValue: 1 << 3)
                #endif
            default: break
            }
            #if compiler(>=6.4.4)
            if #available(iOS 27.3, macOS 27.3, visionOS 27.3, *), name == "removeAppleReferenceImage" {
                return .removeAppleReferenceImage
            }
            #endif
            return nil
        }
    }
}

extension SetAlgebra {
    /// Reads one option or a list of them, such as `.search` or `[.search, .stagingArea]`.
    init?(syntax: ModifierExpr, base: String, option: (String) -> Self?) {
        let expressions = if case .array(let elements) = syntax { elements } else { [syntax] }
        var options = Self()
        for expression in expressions {
            guard let next = expression.memberName(allowingBase: base).flatMap(option) else { return nil }
            options.formUnion(next)
        }
        self = options
    }
}

#if compiler(>=6.4.4)
@available(iOS 27.3, macOS 27.3, visionOS 27.3, *)
extension PHPickerAspectRatio: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        if syntax.memberName(allowingBase: "PHPickerAspectRatio") == "device" {
            self = .device
            return
        }
        guard let call = syntax.callValue, call.callee.identifierName == "PHPickerAspectRatio",
              call.arguments.count == 1, let argument = call.arguments.first, argument.label == nil,
              let ratio = CGFloat(syntax: argument.expression), ratio.isFinite, ratio > 0 else { return nil }
        self.init(ratio)
    }
}

@available(iOS 27.3, macOS 27.3, visionOS 27.3, *)
extension PHPickerPrimaryButtonType: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBase: "PHPickerPrimaryButtonType") {
        case "automatic": self = .automatic
        case "hidden": self = .hidden
        case "add": self = .add
        case "done": self = .done
        case "edit": self = .edit
        case "save": self = .save
        case "next": self = .next
        case "choose": self = .choose
        case "continue": self = .continue
        default: return nil
        }
    }
}

@available(iOS 27.3, macOS 27.3, visionOS 27.3, *)
extension PHPickerSecondaryButtonType: SyntaxConvertible {
    init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBase: "PHPickerSecondaryButtonType") {
        case "automatic": self = .automatic
        case "hidden": self = .hidden
        case "cancel": self = .cancel
        case "back": self = .back
        case "close": self = .close
        case "clear": self = .clear
        default: return nil
        }
    }
}
#endif
#endif
#endif
