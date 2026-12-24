#if !os(tvOS)
import PhotosUI
import SwiftUI

extension PhotosPickerSelectionBehavior: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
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
    public init?(syntax: ModifierExpr) {
        switch syntax.memberName(allowingBase: "PhotosPickerItem.EncodingDisambiguationPolicy") {
        case "automatic": self = .automatic
        case "current": self = .current
        case "compatible": self = .compatible
        default: return nil
        }
    }
}

extension PHPickerFilter: SyntaxConvertible {
    public init?(syntax: ModifierExpr) {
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
    public init?(syntax: ModifierExpr) {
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
#endif
#endif
