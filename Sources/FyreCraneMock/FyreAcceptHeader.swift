import CCraneMock
import Foundation
import FyreBridge

public enum FyreMediaType {
    public static let swiftUIVML = "text/swiftui+vml"
}

extension FyreClientProfile {
    /// The `Accept` header with which a window that looks like this asks one of the app's own sites.
    public var acceptHeaderValue: String {
        var encoder = CraneWireEncoder(capacity: 256)
        encoder.writeClientProfile(self)
        var outHeader = crane_owned_bytes_t()
        let status = withCraneBytes(encoder.bytes) { crane_accept_format($0, &outHeader) }
        defer { crane_bytes_free(outHeader) }
        return status == CRANE_MOCK_OK ? craneOwnedBytesToString(outHeader) : FyreMediaType.swiftUIVML
    }
}

/// What the `Accept` header of a request says about the window that asks.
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

    /// The header with which a window asks that looks like this.
    public init(_ profile: FyreClientProfile) {
        self.init(
            rawHeader: profile.acceptHeaderValue,
            mediaType: FyreMediaType.swiftUIVML,
            parameters: Dictionary(uniqueKeysWithValues: profile.orderedParameters),
            profile: profile
        )
    }

    /// Reads a header. If it names `text/swiftui+vml` several times, the one with the highest priority counts. What it does not say comes
    /// from `fallbackProfile`.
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
