import CCraneMock
import Foundation
#if os(iOS)
import Synchronization
#if !targetEnvironment(simulator)
import Darwin
#endif
#endif
#if canImport(UIKit) && !os(watchOS)
import UIKit
#endif

// MARK: - VML Content Negotiation Types (RFC 6838 / RFC 6839 / RFC 9110)

/// Canonical media type for SwiftUI View Markup Language (`text/swiftui+vml`).
public enum FyreMediaType {
    /// Primary RFC 6839 structured-syntax media type: SwiftUI vocabulary encoded in VML.
    public static let swiftUIVML = "text/swiftui+vml"

    /// Legacy alias accepted by the RFC 9110 parser for backwards compatibility.
    public static let legacyApplicationSwiftUIVML = "application/swiftui+vml"

    /// Default HTTP `Content-Type` response header for SwiftUI VML documents.
    public static let swiftUIVMLContentType = "text/swiftui+vml; charset=utf-8"
}

/// Target Apple device platform advertised in `Accept: text/swiftui+vml; target=<platform>`.
public enum FyreTargetPlatform: String, Sendable, Equatable, Hashable, CaseIterable {
    case ios
    case ipados
    case macos
    case tvos
    case watchos
    case visionos

    /// Display name for UI chrome and diagnostics.
    public var displayName: String {
        switch self {
        case .ios: return "iOS"
        case .ipados: return "iPadOS"
        case .macos: return "macOS"
        case .tvos: return "tvOS"
        case .watchos: return "watchOS"
        case .visionos: return "visionOS"
        }
    }

    /// Primary interaction input modality for this platform.
    public var defaultInputModality: FyreInputModality {
        switch self {
        case .ios, .ipados: return .touch
        case .macos: return .pointer
        case .tvos: return .focus
        case .watchos: return .crown
        case .visionos: return .gaze
        }
    }
}

/// Primary input modality advertised in `input=<modality>`.
public enum FyreInputModality: String, Sendable, Equatable, Hashable, CaseIterable {
    case touch
    case pointer
    case focus
    case crown
    case gaze
}

/// Active spatial scene presentation mode on visionOS (`spatial=<mode>`).
public enum FyreSpatialMode: String, Sendable, Equatable, Hashable, CaseIterable {
    case window
    case volume
    case immersive
}

/// Current viewport orientation (`orientation=portrait|landscape`).
public enum FyreOrientation: String, Sendable, Equatable, Hashable, CaseIterable {
    case portrait
    case landscape
}

/// SwiftUI horizontal/vertical size class (`h-size` / `v-size`).
public enum FyreSizeClass: String, Sendable, Equatable, Hashable, CaseIterable {
    case compact
    case regular
}

/// Display color gamut (`gamut=srgb|p3|rec2020`).
public enum FyreDisplayGamut: String, Sendable, Equatable, Hashable, CaseIterable {
    case srgb
    case p3
    case rec2020
}

/// Text/interface contrast level (`contrast=standard|increased`).
public enum FyreContrastLevel: String, Sendable, Equatable, Hashable, CaseIterable {
    case standard
    case increased
}

/// Writing/layout direction (`dir=ltr|rtl`).
public enum FyreLayoutDirection: String, Sendable, Equatable, Hashable, CaseIterable {
    case ltr
    case rtl
}

/// Locale measurement unit system (`measure=metric|us|uk`).
public enum FyreMeasurementSystem: String, Sendable, Equatable, Hashable, CaseIterable {
    case metric
    case us
    case uk
}

/// Preferred clock hour cycle (`hour-cycle=h12|h23`).
public enum FyreHourCycle: String, Sendable, Equatable, Hashable, CaseIterable {
    case h12
    case h23
}

/// Complete, live-updatable client platform and environment profile serialized into
/// the HTTP `Accept: text/swiftui+vml; ...` header and kept synchronized at runtime
/// whenever dynamic properties (such as `orientation`, `color-scheme`, size classes,
/// `dynamic-type`, or `spatial` mode) change.
public struct FyreClientProfile: Sendable, Equatable {
    // Platform & OS
    public var target: FyreTargetPlatform
    public var osVersion: String
    public var input: FyreInputModality
    public var spatial: FyreSpatialMode?

    // Layout & Display
    public var orientation: FyreOrientation
    public var horizontalSizeClass: FyreSizeClass
    public var verticalSizeClass: FyreSizeClass
    public var displayScale: Double
    public var displayGamut: FyreDisplayGamut

    // Appearance & Accessibility
    public var colorScheme: FyreColorScheme
    public var contrast: FyreContrastLevel
    public var reducedMotion: Bool
    public var reducedTransparency: Bool
    public var dynamicType: String
    public var boldText: Bool

    // i18n & l10n
    public var locale: String
    public var layoutDirection: FyreLayoutDirection
    public var timeZone: String
    public var calendar: String
    public var measurementSystem: FyreMeasurementSystem
    public var hourCycle: FyreHourCycle

    public init(
        target: FyreTargetPlatform,
        osVersion: String,
        input: FyreInputModality? = nil,
        spatial: FyreSpatialMode? = nil,
        orientation: FyreOrientation = .portrait,
        horizontalSizeClass: FyreSizeClass = .regular,
        verticalSizeClass: FyreSizeClass = .regular,
        displayScale: Double = 2.0,
        displayGamut: FyreDisplayGamut = .p3,
        colorScheme: FyreColorScheme = .light,
        contrast: FyreContrastLevel = .standard,
        reducedMotion: Bool = false,
        reducedTransparency: Bool = false,
        dynamicType: String = "large",
        boldText: Bool = false,
        locale: String = "en-US",
        layoutDirection: FyreLayoutDirection = .ltr,
        timeZone: String = "UTC",
        calendar: String = "gregorian",
        measurementSystem: FyreMeasurementSystem = .metric,
        hourCycle: FyreHourCycle = .h23
    ) {
        self.target = target
        self.osVersion = osVersion
        self.input = input ?? target.defaultInputModality
        self.spatial = spatial ?? (target == .visionos ? .window : nil)
        self.orientation = orientation
        self.horizontalSizeClass = horizontalSizeClass
        self.verticalSizeClass = verticalSizeClass
        self.displayScale = (displayScale.isFinite && displayScale > 0) ? displayScale : 1.0
        self.displayGamut = displayGamut
        self.colorScheme = colorScheme
        self.contrast = contrast
        self.reducedMotion = reducedMotion
        self.reducedTransparency = reducedTransparency
        self.dynamicType = dynamicType.isEmpty ? "large" : dynamicType
        self.boldText = boldText
        self.locale = locale.isEmpty ? "en-US" : locale
        self.layoutDirection = layoutDirection
        self.timeZone = timeZone.isEmpty ? "UTC" : timeZone
        self.calendar = calendar.isEmpty ? "gregorian" : calendar
        self.measurementSystem = measurementSystem
        self.hourCycle = hourCycle
    }

    /// Builds a profile reflecting the current Apple device, OS version, locale, timezone,
    /// calendar, measurement system, and clock preference.
    public static func currentSystemDefault(
        target overrideTarget: FyreTargetPlatform? = nil,
        spatial: FyreSpatialMode? = nil,
        locale: Locale = .current,
        timeZone: TimeZone = .current
    ) -> FyreClientProfile {
        let resolvedTarget = overrideTarget ?? detectedTargetPlatform()
        let v = ProcessInfo.processInfo.operatingSystemVersion
        let osVersion = "\(v.majorVersion).\(v.minorVersion)"

        let defaultOrientation: FyreOrientation
        let defaultHSize: FyreSizeClass
        let defaultVSize: FyreSizeClass
        let defaultScale: Double
        switch resolvedTarget {
        case .ios:
            defaultOrientation = .portrait
            defaultHSize = .compact
            defaultVSize = .regular
            defaultScale = 3.0
        case .ipados:
            defaultOrientation = .landscape
            defaultHSize = .regular
            defaultVSize = .regular
            defaultScale = 2.0
        case .macos:
            defaultOrientation = .landscape
            defaultHSize = .regular
            defaultVSize = .regular
            defaultScale = 2.0
        case .tvos:
            defaultOrientation = .landscape
            defaultHSize = .regular
            defaultVSize = .regular
            defaultScale = 2.0
        case .watchos:
            defaultOrientation = .portrait
            defaultHSize = .compact
            defaultVSize = .compact
            defaultScale = 2.0
        case .visionos:
            defaultOrientation = .landscape
            defaultHSize = .regular
            defaultVSize = .regular
            defaultScale = 2.0
        }

        let bcp47Locale = locale.identifier.replacingOccurrences(of: "_", with: "-")
        let dir: FyreLayoutDirection = (locale.language.characterDirection == .rightToLeft) ? .rtl : .ltr
        let calendarName = Self.canonicalCalendarName(locale.calendar.identifier)
        let measure: FyreMeasurementSystem = {
            switch locale.measurementSystem {
            case .us: return .us
            case .uk: return .uk
            default: return .metric
            }
        }()
        let hourCycle: FyreHourCycle = {
            switch locale.hourCycle {
            case .oneToTwelve, .zeroToEleven:
                return .h12
            default:
                return .h23
            }
        }()

        return FyreClientProfile(
            target: resolvedTarget,
            osVersion: osVersion,
            input: resolvedTarget.defaultInputModality,
            spatial: spatial ?? (resolvedTarget == .visionos ? .window : nil),
            orientation: defaultOrientation,
            horizontalSizeClass: defaultHSize,
            verticalSizeClass: defaultVSize,
            displayScale: defaultScale,
            displayGamut: .p3,
            colorScheme: .light,
            contrast: .standard,
            reducedMotion: false,
            reducedTransparency: false,
            dynamicType: "large",
            boldText: false,
            locale: bcp47Locale,
            layoutDirection: dir,
            timeZone: timeZone.identifier,
            calendar: calendarName,
            measurementSystem: measure,
            hourCycle: hourCycle
        )
    }

    #if os(iOS)
    private static let cachedTargetPlatform = Mutex<FyreTargetPlatform?>(nil)

    /// Captures the authoritative `UIDevice.current.userInterfaceIdiom` on the main actor
    /// so later off-main-thread profile reads never block on the main queue.
    @MainActor
    public static func warmTargetPlatformCache() {
        let detected: FyreTargetPlatform = UIDevice.current.userInterfaceIdiom == .pad ? .ipados : .ios
        cachedTargetPlatform.withLock { $0 = detected }
    }

    private static func fallbackHardwareTargetPlatform() -> FyreTargetPlatform {
        #if targetEnvironment(simulator)
        let env = ProcessInfo.processInfo.environment
        if let model = env["SIMULATOR_MODEL_IDENTIFIER"] ?? env["SIMULATOR_DEVICE_NAME"],
           model.localizedCaseInsensitiveContains("iPad") {
            return .ipados
        }
        return .ios
        #else
        var size: Int = 0
        guard sysctlbyname("hw.machine", nil, &size, nil, 0) == 0, size > 0 else {
            return .ios
        }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("hw.machine", &buffer, &size, nil, 0) == 0 else {
            return .ios
        }
        let machine = buffer.withUnsafeBufferPointer { ptr -> String in
            guard let base = ptr.baseAddress else { return "" }
            return String(cString: base)
        }
        return machine.hasPrefix("iPad") ? .ipados : .ios
        #endif
    }
    #else
    /// No-op on non-iOS Apple platforms whose target platform is known at compile time.
    @MainActor
    public static func warmTargetPlatformCache() {}
    #endif

    /// Detects the active Apple platform target (`ios`, `ipados`, `macos`, `tvos`, `watchos`, `visionos`).
    public static func detectedTargetPlatform() -> FyreTargetPlatform {
        #if os(macOS)
        return .macos
        #elseif os(tvOS)
        return .tvos
        #elseif os(watchOS)
        return .watchos
        #elseif os(visionOS)
        return .visionos
        #elseif os(iOS)
        if let cached = cachedTargetPlatform.withLock({ $0 }) {
            return cached
        }
        if Thread.isMainThread {
            let detected: FyreTargetPlatform = MainActor.assumeIsolated {
                UIDevice.current.userInterfaceIdiom == .pad ? .ipados : .ios
            }
            cachedTargetPlatform.withLock { $0 = detected }
            return detected
        }
        return fallbackHardwareTargetPlatform()
        #else
        return .macos
        #endif
    }

    /// Ordered key-value pairs emitted as RFC 9110 parameters on `Accept: text/swiftui+vml`.
    public var orderedParameters: [(key: String, value: String)] {
        var pairs: [(String, String)] = [
            ("target", target.rawValue),
            ("os", osVersion),
            ("input", input.rawValue),
        ]
        if let spatial {
            pairs.append(("spatial", spatial.rawValue))
        }
        pairs.append(contentsOf: [
            ("orientation", orientation.rawValue),
            ("h-size", horizontalSizeClass.rawValue),
            ("v-size", verticalSizeClass.rawValue),
            ("scale", Self.formatScale(displayScale)),
            ("gamut", displayGamut.rawValue),
            ("color-scheme", colorScheme.rawValue),
            ("contrast", contrast.rawValue),
            ("reduced-motion", reducedMotion ? "true" : "false"),
            ("reduced-transparency", reducedTransparency ? "true" : "false"),
            ("dynamic-type", dynamicType),
            ("bold-text", boldText ? "true" : "false"),
            ("locale", locale),
            ("dir", layoutDirection.rawValue),
            ("tz", timeZone),
            ("calendar", calendar),
            ("measure", measurementSystem.rawValue),
            ("hour-cycle", hourCycle.rawValue),
        ])
        return pairs
    }

    /// RFC 9110 serialized `Accept` header value, delegated to `crane_accept_format` in `CCraneMock`.
    public var acceptHeaderValue: String {
        var encoder = CraneWireEncoder(capacity: 256)
        encoder.writeClientProfile(self)
        var outHeader = crane_owned_bytes_t()
        let status = withCraneBytes(encoder.bytes) { wireBytes in
            crane_accept_format(wireBytes, &outHeader)
        }
        defer { crane_bytes_free(outHeader) }
        guard status == CRANE_MOCK_OK else {
            return FyreMediaType.swiftUIVML
        }
        return craneOwnedBytesToString(outHeader)
    }

    /// Canonical BCP 47 calendar identifier.
    public static func canonicalCalendarName(_ identifier: Calendar.Identifier) -> String {
        switch identifier {
        case .gregorian: return "gregorian"
        case .buddhist: return "buddhist"
        case .chinese: return "chinese"
        case .coptic: return "coptic"
        case .ethiopicAmeteMihret: return "ethiopic"
        case .ethiopicAmeteAlem: return "ethioaa"
        case .hebrew: return "hebrew"
        case .iso8601: return "iso8601"
        case .indian: return "indian"
        case .islamic: return "islamic"
        case .islamicCivil: return "islamic-civil"
        case .islamicTabular: return "islamic-tbla"
        case .islamicUmmAlQura: return "islamic-umalqura"
        case .japanese: return "japanese"
        case .persian: return "persian"
        case .republicOfChina: return "roc"
        case .bangla: return "bangla"
        case .gujarati: return "gujarati"
        case .kannada: return "kannada"
        case .malayalam: return "malayalam"
        case .marathi: return "marathi"
        case .odia: return "odia"
        case .tamil: return "tamil"
        case .telugu: return "telugu"
        case .vikram: return "vikram"
        case .dangi: return "dangi"
        case .vietnamese: return "vietnamese"
        @unknown default: return "gregorian"
        }
    }

    private static func formatScale(_ scale: Double) -> String {
        let rounded = scale.rounded()
        if abs(scale - rounded) < 0.001 {
            return String(Int(rounded))
        }
        return String(format: "%.2g", scale)
    }
}

// MARK: - RFC 9110 Accept Header Parser

/// Parsed result of an HTTP `Accept` header carrying a SwiftUI VML media range
/// (`text/swiftui+vml; target=...` or legacy `application/swiftui+vml`).
public struct FyreAcceptHeader: Sendable, Equatable {
    public let rawHeader: String
    public let mediaType: String
    public let quality: Double
    public let parameters: [String: String]
    public let profile: FyreClientProfile

    public init(
        rawHeader: String,
        mediaType: String,
        quality: Double = 1.0,
        parameters: [String: String],
        profile: FyreClientProfile
    ) {
        self.rawHeader = rawHeader
        self.mediaType = mediaType
        self.quality = quality
        self.parameters = parameters
        self.profile = profile
    }

    /// Parses an RFC 9110 `Accept` header string via `crane_accept_parse_detailed` in `CCraneMock`,
    /// selecting the highest-priority `text/swiftui+vml` (or legacy `application/swiftui+vml`)
    /// media range and hydrating a typed ``FyreClientProfile`` from its parameters.
    public static func parse(
        _ header: String,
        fallbackProfile: FyreClientProfile = FyreClientProfile(target: .ios, osVersion: "18.0")
    ) -> FyreAcceptHeader? {
        var outWire = crane_owned_bytes_t()
        var quality: Double = 1.0
        let status = withCraneBytes(header) { headerBytes in
            withCraneBytes("swiftui") { dialectBytes in
                crane_accept_parse_detailed(headerBytes, dialectBytes, &outWire, &quality)
            }
        }
        defer { crane_bytes_free(outWire) }
        guard status == CRANE_MOCK_OK else {
            return nil
        }
        var decoder = CraneWireDecoder(owned: outWire)
        guard let wireProfile = try? decoder.readWireClientProfile() else {
            return nil
        }
        var params: [String: String] = [:]
        params.reserveCapacity(wireProfile.params.count)
        for (key, value) in wireProfile.params {
            params[key] = value
        }
        let profile = hydrateProfile(from: params, fallback: fallbackProfile)
        return FyreAcceptHeader(
            rawHeader: header,
            mediaType: wireProfile.mediaType,
            quality: quality,
            parameters: params,
            profile: profile
        )
    }

    static func hydrateProfile(
        from wireProfile: CraneWireClientProfile,
        fallback: FyreClientProfile = FyreClientProfile(target: .ios, osVersion: "18.0")
    ) -> FyreClientProfile {
        var params: [String: String] = [:]
        params.reserveCapacity(wireProfile.params.count)
        for (key, value) in wireProfile.params {
            params[key.lowercased()] = value
        }
        return hydrateProfile(from: params, fallback: fallback)
    }

    static func hydrateProfile(
        from params: [String: String],
        fallback: FyreClientProfile
    ) -> FyreClientProfile {
        let target = params["target"].flatMap { FyreTargetPlatform(rawValue: $0.lowercased()) } ?? fallback.target
        let osVersion = params["os"] ?? fallback.osVersion
        let input = params["input"].flatMap { FyreInputModality(rawValue: $0.lowercased()) }
            ?? target.defaultInputModality
        let spatial = params["spatial"].flatMap { FyreSpatialMode(rawValue: $0.lowercased()) }
            ?? (target == .visionos ? (fallback.spatial ?? .window) : nil)
        let orientation = params["orientation"].flatMap { FyreOrientation(rawValue: $0.lowercased()) }
            ?? fallback.orientation
        let hSize = params["h-size"].flatMap { FyreSizeClass(rawValue: $0.lowercased()) }
            ?? fallback.horizontalSizeClass
        let vSize = params["v-size"].flatMap { FyreSizeClass(rawValue: $0.lowercased()) }
            ?? fallback.verticalSizeClass
        let scale = params["scale"].flatMap(Double.init) ?? fallback.displayScale
        let gamut = params["gamut"].flatMap { FyreDisplayGamut(rawValue: $0.lowercased()) }
            ?? fallback.displayGamut
        let colorScheme = params["color-scheme"].flatMap { FyreColorScheme(rawValue: $0.lowercased()) }
            ?? fallback.colorScheme
        let contrast = params["contrast"].flatMap { FyreContrastLevel(rawValue: $0.lowercased()) }
            ?? fallback.contrast
        let reducedMotion = params["reduced-motion"].map { $0.lowercased() == "true" }
            ?? fallback.reducedMotion
        let reducedTransparency = params["reduced-transparency"].map { $0.lowercased() == "true" }
            ?? fallback.reducedTransparency
        let dynamicType = params["dynamic-type"] ?? fallback.dynamicType
        let boldText = params["bold-text"].map { $0.lowercased() == "true" }
            ?? fallback.boldText
        let locale = params["locale"] ?? fallback.locale
        let dir = params["dir"].flatMap { FyreLayoutDirection(rawValue: $0.lowercased()) }
            ?? fallback.layoutDirection
        let tz = params["tz"] ?? fallback.timeZone
        let calendar = params["calendar"] ?? fallback.calendar
        let measure = params["measure"].flatMap { FyreMeasurementSystem(rawValue: $0.lowercased()) }
            ?? fallback.measurementSystem
        let hourCycle = params["hour-cycle"].flatMap { FyreHourCycle(rawValue: $0.lowercased()) }
            ?? fallback.hourCycle

        return FyreClientProfile(
            target: target,
            osVersion: osVersion,
            input: input,
            spatial: spatial,
            orientation: orientation,
            horizontalSizeClass: hSize,
            verticalSizeClass: vSize,
            displayScale: scale,
            displayGamut: gamut,
            colorScheme: colorScheme,
            contrast: contrast,
            reducedMotion: reducedMotion,
            reducedTransparency: reducedTransparency,
            dynamicType: dynamicType,
            boldText: boldText,
            locale: locale,
            layoutDirection: dir,
            timeZone: tz,
            calendar: calendar,
            measurementSystem: measure,
            hourCycle: hourCycle
        )
    }
}
