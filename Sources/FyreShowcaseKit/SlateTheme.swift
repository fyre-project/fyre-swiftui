import Foundation

/// Visual theme for the Slate showcase, switching external `text/swiftui+vss` stylesheets
/// over the exact same VML markup.
public enum SlateTheme: String, CaseIterable, Identifiable, Hashable, Sendable {
    case system
    case editorial
    case cinema

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .system:
            return "System"
        case .editorial:
            return "Editorial"
        case .cinema:
            return "Cinema"
        }
    }

    public var subtitle: String {
        switch self {
        case .system:
            return "Native platform materials, Dynamic Type, and standard controls"
        case .editorial:
            return "Archival festival monograph with Spectral serif typography"
        case .cinema:
            return "Darkroom screening theatre with condensed display type and burnished gold"
        }
    }

    public var stylesheetPath: String {
        "/styles/\(rawValue).vss"
    }
}
