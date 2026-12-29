import Foundation

/// Public route alias mapping Slate's top-level app sections onto showcase navigation.
public typealias ShowcaseRoute = SlateSection

extension SlateSection {
    /// Parses a route path or section identifier (such as `/`, `/screening`, `/films/salt-and-static`,
    /// `/production`, `/archive`, `/composer`, `/composer/notes`, `/on-set`, `/on-set/call-sheet`,
    /// or `/stage`) into a Slate URL.
    public static func parse(routeArgument raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let normalized = trimmed.hasPrefix("/") ? trimmed : "/\(trimmed)"
        let lower = normalized.lowercased()

        if lower == "/" {
            return SlateCatalog.url(path: "/")
        }
        if let section = SlateSection(rawValue: lower) {
            return section.url
        }
        if lower == "/onset" {
            return SlateSection.onSet.url
        }
        if lower.hasPrefix("/films/") {
            let slug = String(lower.dropFirst("/films/".count))
            guard SlateCatalog.films.contains(where: { $0.id == slug }) else {
                return nil
            }
            return SlateCatalog.url(path: "/films/\(slug)")
        }
        switch lower {
        case "/composer/notes", "/on-set/call-sheet", "/on-set/dailies-sync":
            return SlateCatalog.url(path: lower)
        default:
            return nil
        }
    }

    /// Maps any supported Slate path back to its top-level section.
    public static func section(forPath rawPath: String) -> SlateSection {
        let path = rawPath.lowercased()
        if path == "/" || path == "/screening" || path.hasPrefix("/films/") {
            return .screening
        }
        if path.hasPrefix("/production") {
            return .production
        }
        if path.hasPrefix("/archive") {
            return .archive
        }
        if path.hasPrefix("/composer") {
            return .composer
        }
        if path.hasPrefix("/on-set") || path == "/onset" {
            return .onSet
        }
        if path.hasPrefix("/stage") || path.hasPrefix("/vision/") {
            return .stage
        }
        return .screening
    }

    /// Parses `--route /path` or `--route=/path` from launch arguments.
    public static func routeURL(fromArguments args: [String]) -> URL? {
        for idx in args.indices {
            let arg = args[idx]
            let raw: String?
            if arg == "--route", args.indices.contains(idx + 1) {
                raw = args[idx + 1]
            } else if arg.hasPrefix("--route=") {
                raw = String(arg.dropFirst("--route=".count))
            } else {
                raw = nil
            }
            if let raw, let url = parse(routeArgument: raw) {
                return url
            }
        }
        return nil
    }

    /// Parses `--theme system|editorial|cinema` or `--theme=...` from launch arguments.
    public static func theme(fromArguments args: [String]) -> SlateTheme? {
        for idx in args.indices {
            let arg = args[idx]
            let raw: String?
            if arg == "--theme", args.indices.contains(idx + 1) {
                raw = args[idx + 1]
            } else if arg.hasPrefix("--theme=") {
                raw = String(arg.dropFirst("--theme=".count))
            } else {
                raw = nil
            }
            if let raw,
               let parsed = SlateTheme(rawValue: raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) {
                return parsed
            }
        }
        return nil
    }
}
