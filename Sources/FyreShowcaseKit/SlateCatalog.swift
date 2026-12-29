import Foundation
import FyreBridge

/// Primary workspace sections in the Slate film-studio showcase.
public enum SlateSection: String, CaseIterable, Identifiable, Sendable {
    case screening = "/screening"
    case production = "/production"
    case archive = "/archive"
    case composer = "/composer"
    case onSet = "/on-set"
    case stage = "/stage"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .screening:
            return "Screening"
        case .production:
            return "Production"
        case .archive:
            return "Archive"
        case .composer:
            return "Composer"
        case .onSet:
            return "On Set"
        case .stage:
            return "Stage"
        }
    }

    public var systemImage: String {
        switch self {
        case .screening:
            return "film.stack"
        case .production:
            return "list.bullet.clipboard"
        case .archive:
            return "archivebox"
        case .composer:
            return "slider.horizontal.3"
        case .onSet:
            return "movieclapper"
        case .stage:
            return "cube.transparent"
        }
    }

    public var url: URL { SlateCatalog.url(path: rawValue) }
}

/// An authored Northlight Pictures production featured in the Slate catalog.
struct SlateFilm: Identifiable, Sendable, Equatable {
    let id: String
    let title: String
    let director: String
    let year: Int
    let runtimeMinutes: Int
    let format: String
    let aspectRatio: String
    let status: String
    let logline: String
    let synopsis: String
    let cast: [String]
    let cinematographer: String
    let location: String
    let gradeHex: String
    let posterURL: String
    let dailyClipURL: String
    let screeningTime: String
    let reelCount: Int
}

/// A shooting schedule row on the Production Desk.
struct SlateScheduleRow: Identifiable, Sendable, Equatable {
    let id: String
    let scene: String
    let location: String
    let setup: String
    let cast: String
    let status: String
    let duration: String
    let lens: String
    let notes: String
}

/// A reorderable storyboard shot for Reel 2 of *Salt & Static*.
struct SlateStoryboardShot: Identifiable, Sendable, Equatable {
    let id: String
    let code: String
    let title: String
    let framing: String
    let durationSeconds: Int
}

/// A single shot entry in the deterministic 10,000-shot studio archive.
struct SlateArchiveShot: Identifiable, Sendable, Equatable {
    let id: String
    let code: String
    let filmSlug: String
    let scene: String
    let setup: String
    let format: String
    let category: String
    let tags: [String]
    let status: String
}

/// Mutable form state for the Scene Composer and live call sheet generator.
struct SlateSceneDraft: Sendable, Equatable {
    var sceneCode: String = "SC 14A"
    var title: String = "Storm Pier Arrival"
    var directorNotes: String = "Hold on lantern flicker for 4 beats before Maren steps into frame."
    var screenerPIN: String = "2435"
    var circleTake: Bool = true
    var ndStop: Double = 1.8
    var takeCount: Int = 3
    var cameraRig: String = "Arricam LT 35mm"
    var lightingSetup: String = "Natural"
    var callTimeISO: String = "2026-10-14T05:30:00Z"
    var pickupDates: [String] = ["2026-10-15", "2026-10-18"]
    var gradeTintHex: String = "#2E4A62"
    var scoutPhotoCount: Int = 1
    var validationMessage: String?
    var confirmationMessage: String?
    var isScriptNoteDirty: Bool = false
    var scriptNoteTitle: String = "SC 14A Director Notes"
    var showFindNavigator: Bool = false
}

/// Spatial blocking state for the Stage Blocking view and visionOS scenes.
struct SlateStageState: Sendable, Equatable {
    var cameraAngleDegrees: Int = 25
    var presetIndex: Int = 0
    var dollyDistanceMeters: Double = 2.4
    var selectedRig: String = "Camera Dolly A · 40mm Anamorphic"
    var isImmersiveOpen: Bool = false
}

/// Complete mutable application state shared by the Slate showcase routes and controller.
struct SlateAppState: Sendable, Equatable {
    var theme: SlateTheme = .editorial
    var activeSection: SlateSection = .screening
    var activeFilmSlug: String = "salt-and-static"
    var watchlistSlugs: Set<String> = ["salt-and-static", "the-glass-orchard"]
    var selectedScheduleID: String = "SC-14A"
    var showShotInspector: Bool = false
    var pastedScriptSnippet: String = "Paste script sides or shot notes from the clipboard."
    var storyboard: [SlateStoryboardShot] = SlateCatalog.defaultStoryboard
    var archiveQuery: String = ""
    var archiveScope: String = "all"
    var archiveSyncCount: Int = 0
    var archiveLastLatencyMs: Double?
    var sceneDraft: SlateSceneDraft = SlateSceneDraft()
    var isOnSetOffline: Bool = false
    var cueTakeNumber: Int = 3
    var cueTriggerCount: Int = 0
    var watchFocusMeters: Double = 2.8
    var stage: SlateStageState = SlateStageState()
    var lastScreeningNotice: String?
}

/// Domain catalog, deterministic archive search, and VML subtree helpers for Northlight Pictures.
enum SlateCatalog {
    static let baseURL = URL(string: "https://slate.fyre.local")!
    static let totalArchiveCount = 10_000

    static func url(path: String) -> URL {
        let normalized = path.hasPrefix("/") ? path : "/\(path)"
        if let resolved = URL(string: normalized, relativeTo: baseURL)?.absoluteURL {
            return resolved
        }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "slate.fyre.local"
        components.path = normalized
        return components.url ?? baseURL
    }

    // MARK: - Northlight Pictures Catalog

    static let films: [SlateFilm] = [
        SlateFilm(
            id: "salt-and-static",
            title: "Salt & Static",
            director: "Hanna Lindholm",
            year: 2026,
            runtimeMinutes: 114,
            format: "35mm",
            aspectRatio: "1.85:1",
            status: "Principal · Day 12",
            logline: "A maritime radio archivist on the Faroe coast uncovers a recurring weather-band broadcast that predicts coastal blackouts down to the minute.",
            synopsis: "Across one winter gale in Klaksvík, sound recordist Maren Solberg traces an unlicensed coastal beacon back to a decommissioned lighthouse station. Shot on Kodak Vision3 500T with practical sodium and storm-lantern fixtures, Northlight Pictures treats sea fog and magnetic tape decay as living characters.",
            cast: ["Astrid Nørgaard", "Tomasz Kowalski", "Elinor Vance", "Henrik Dalgaard"],
            cinematographer: "Soren Albers",
            location: "Klaksvík Harbor, Faroe Islands",
            gradeHex: "#2E4A62",
            posterURL: SlateAssets.posterURL(slug: "salt-and-static"),
            dailyClipURL: SlateAssets.dailyClipURL,
            screeningTime: "19:30 · Screening Room A",
            reelCount: 6
        ),
        SlateFilm(
            id: "night-train-valencia",
            title: "Night Train to Valencia",
            director: "Mateo Serrano",
            year: 2026,
            runtimeMinutes: 102,
            format: "Anamorphic 35mm",
            aspectRatio: "2.39:1",
            status: "Picture Lock · Reel 5",
            logline: "Two estranged film-restorer siblings cross Spain on the last overnight sleeper to deliver a fragile nitrate workprint before dawn.",
            synopsis: "Between Zaragoza and Valencia, Clara and Martín share a cramped sleeper berth with three climate-sealed film cans and a decades-old family rift. Captured on vintage Kowa anamorphics at T2.8, the cabin glows in sodium-vapor amber as station stops compress forty years of silence into seven hours.",
            cast: ["Lucía Benítez", "Diego Morales", "Claire Roux", "Javier Prieto"],
            cinematographer: "Inés Castellanos",
            location: "Teruel Rail Corridor, Spain",
            gradeHex: "#8C5230",
            posterURL: SlateAssets.posterURL(slug: "night-train-valencia"),
            dailyClipURL: SlateAssets.dailyClipURL,
            screeningTime: "21:15 · Screening Room B",
            reelCount: 5
        ),
        SlateFilm(
            id: "the-glass-orchard",
            title: "The Glass Orchard",
            director: "Nadia Okafor",
            year: 2025,
            runtimeMinutes: 121,
            format: "35mm · 1.66:1",
            aspectRatio: "1.66:1",
            status: "Festival Print Ready",
            logline: "Inside a decaying Victorian botanical conservatory, a seed-bank curator fights a municipal auction by cataloging one final winter bloom.",
            synopsis: "Filmed over four consecutive dawns inside an unheated iron-and-glass palm house in Ghent, Nadia Okafor's chamber drama follows botanist Beatrice Osei as condensation, frost, and eviction notices close in on her century-old archive of heirloom citrus cuttings.",
            cast: ["Amara Mensah", "Willem Vermeer", "Simone Laurent", "Gideon Frost"],
            cinematographer: "Klara Peeters",
            location: "Botanical Conservatory, Ghent",
            gradeHex: "#3D5A47",
            posterURL: SlateAssets.posterURL(slug: "the-glass-orchard"),
            dailyClipURL: SlateAssets.dailyClipURL,
            screeningTime: "18:00 · Archive Theater",
            reelCount: 6
        ),
        SlateFilm(
            id: "copper-frequency",
            title: "Copper Frequency",
            director: "Kenji Takahashi",
            year: 2026,
            runtimeMinutes: 108,
            format: "65mm Digital",
            aspectRatio: "2.20:1",
            status: "Color Grading · DI Suite 2",
            logline: "In an abandoned Mojave copper refinery, an acoustic engineer records structural resonances that reveal a buried subterranean canal.",
            synopsis: "Shot in large-format 65mm across dusk-lit slag heaps and resonant steel silos, Copper Frequency follows field engineer Jun Hayashi as contact microphones turn industrial ruin into an instrument. Mixed in spatial audio for Northlight Pictures' autumn repertory slate.",
            cast: ["Ren Watanabe", "Elena Rostova", "Marcus Vance", "Tessa Delgado"],
            cinematographer: "David Lindstrom",
            location: "Bisbee Smelter Ridge, Arizona",
            gradeHex: "#9B5A32",
            posterURL: SlateAssets.posterURL(slug: "copper-frequency"),
            dailyClipURL: SlateAssets.dailyClipURL,
            screeningTime: "20:00 · Mix Stage 1",
            reelCount: 5
        ),
    ]

    static func film(slug: String) -> SlateFilm {
        films.first { $0.id == slug } ?? films[0]
    }

    // MARK: - Shooting Schedule (18 Rows: SC-14A through SC-22C)

    static let schedule: [SlateScheduleRow] = [
        SlateScheduleRow(
            id: "SC-14A",
            scene: "Storm Pier Arrival",
            location: "EXT. KLAKSVÍK PIER — DUSK",
            setup: "Dolly Track · 12m",
            cast: "Astrid Nørgaard, Tomasz Kowalski",
            status: "Rolling",
            duration: "45m",
            lens: "40mm Anamorphic",
            notes: "Hold on lantern flicker for 4 beats before Maren enters frame; protect boom from pier wind."
        ),
        SlateScheduleRow(
            id: "SC-14B",
            scene: "Lantern Mooring Insert",
            location: "EXT. KLAKSVÍK PIER — DUSK",
            setup: "Static Sticks",
            cast: "Astrid Nørgaard",
            status: "Up Next",
            duration: "25m",
            lens: "100mm Macro",
            notes: "Match practical wick flicker at 24fps shutter 180; mist spray between takes."
        ),
        SlateScheduleRow(
            id: "SC-14C",
            scene: "Harbor Breakwater Wide",
            location: "EXT. OUTER BREAKWATER — NIGHT",
            setup: "Crane 18ft",
            cast: "Astrid Nørgaard, Henrik Dalgaard",
            status: "Lighting",
            duration: "1h 10m",
            lens: "24mm Wide",
            notes: "Condor HMI backlight behind sea wall; wait for ferry wake to clear frame."
        ),
        SlateScheduleRow(
            id: "SC-15A",
            scene: "Radio Booth Frequency Sweep",
            location: "INT. HARBOR RADIO HUT — NIGHT",
            setup: "Handheld Tight",
            cast: "Astrid Nørgaard",
            status: "Wrapped",
            duration: "50m",
            lens: "35mm Prime",
            notes: "Oscilloscope practical locked to 24Hz sync box; clean wild sound after picture wrap."
        ),
        SlateScheduleRow(
            id: "SC-15B",
            scene: "Reel-to-Reel Tape Splice",
            location: "INT. HARBOR RADIO HUT — NIGHT",
            setup: "Macro Rail",
            cast: "Astrid Nørgaard",
            status: "Wrapped",
            duration: "30m",
            lens: "85mm Macro",
            notes: "Quarter-inch magnetic splice block lit with single tungsten gooseneck."
        ),
        SlateScheduleRow(
            id: "SC-16A",
            scene: "Lighthouse Stairwell Ascent",
            location: "INT. NORTH LIGHTHOUSE — NIGHT",
            setup: "Steadicam Follow",
            cast: "Astrid Nørgaard, Elinor Vance",
            status: "Up Next",
            duration: "1h 05m",
            lens: "28mm Prime",
            notes: "Continuous spiral ascent across three landings; cable-free practical lanterns only."
        ),
        SlateScheduleRow(
            id: "SC-16B",
            scene: "Fresnel Lens Shadow Study",
            location: "INT. LANTERN ROOM — NIGHT",
            setup: "Low-Angle Rig",
            cast: "Elinor Vance",
            status: "Standby",
            duration: "40m",
            lens: "50mm Master",
            notes: "Slow manual prism rotation at 0.25 RPM; check flare falloff on glass housing."
        ),
        SlateScheduleRow(
            id: "SC-17A",
            scene: "Dockside Weather Chart Dispute",
            location: "INT. HARBOR MASTER OFFICE — NIGHT",
            setup: "Two-Camera Cross",
            cast: "Tomasz Kowalski, Henrik Dalgaard",
            status: "Standby",
            duration: "55m",
            lens: "50mm / 75mm",
            notes: "Overhead practical sodium tube dimmed to 40%; keep barograph needle visible."
        ),
        SlateScheduleRow(
            id: "SC-17B",
            scene: "Rain-Streaked Wheelhouse Two-Shot",
            location: "INT. TRAWLER WHEELHOUSE — NIGHT",
            setup: "Process Rig",
            cast: "Astrid Nørgaard, Tomasz Kowalski",
            status: "Lighting",
            duration: "1h 00m",
            lens: "40mm Anamorphic",
            notes: "Rain bars positioned 3m off bow glass; hydrophobic treatment on starboard pane."
        ),
        SlateScheduleRow(
            id: "SC-18A",
            scene: "Sleeper Berth Nitrate Check",
            location: "INT. VALENCIA SLEEPER CAR — NIGHT",
            setup: "Compact Gimbal",
            cast: "Lucía Benítez, Diego Morales",
            status: "Wrapped",
            duration: "50m",
            lens: "40mm Anamorphic",
            notes: "Sodium station-pass lighting cue triggered on track beat 8 and beat 16."
        ),
        SlateScheduleRow(
            id: "SC-18B",
            scene: "Corridor Film Can Handoff",
            location: "INT. SLEEPER CORRIDOR — NIGHT",
            setup: "Steadicam Reverse",
            cast: "Lucía Benítez, Javier Prieto",
            status: "Wrapped",
            duration: "35m",
            lens: "32mm Anamorphic",
            notes: "Narrow 78cm clearance; wireless focus puller positioned in vestibule."
        ),
        SlateScheduleRow(
            id: "SC-19A",
            scene: "Zaragoza Platform Departure",
            location: "EXT. ZARAGOZA PLATFORM 4 — NIGHT",
            setup: "Dolly Track · 18m",
            cast: "Lucía Benítez, Diego Morales",
            status: "Pick-Up",
            duration: "45m",
            lens: "65mm Anamorphic",
            notes: "Capture clean steam-vent plate for background crowd extension."
        ),
        SlateScheduleRow(
            id: "SC-20A",
            scene: "Conservatory Dawn Mist Entrance",
            location: "INT. GHENT PALM HOUSE — DAWN",
            setup: "Slow Slider",
            cast: "Amara Mensah",
            status: "Wrapped",
            duration: "1h 15m",
            lens: "35mm Prime",
            notes: "Natural civil-twilight window lasts 26 minutes; pre-focus all marks at 05:10."
        ),
        SlateScheduleRow(
            id: "SC-20B",
            scene: "Heirloom Citrus Tag Macro",
            location: "INT. GHENT PALM HOUSE — DAWN",
            setup: "Macro Rail",
            cast: "Amara Mensah, Willem Vermeer",
            status: "Wrapped",
            duration: "25m",
            lens: "100mm Macro",
            notes: "Hand-inked archival linen tag dated 1924; soft bounced north skylight."
        ),
        SlateScheduleRow(
            id: "SC-21A",
            scene: "Smelter Silo Contact-Mic Rig",
            location: "INT. BISBEE SILO 3 — DAY",
            setup: "Crane 12ft",
            cast: "Ren Watanabe",
            status: "Standby",
            duration: "55m",
            lens: "45mm Large Format",
            notes: "Record simultaneous dual-channel contact hydrophone feed on Sound Devices."
        ),
        SlateScheduleRow(
            id: "SC-22A",
            scene: "Copper Canyon Dusk Wide",
            location: "EXT. SMELTER RIDGE — DUSK",
            setup: "Static Sticks",
            cast: "Ren Watanabe, Elena Rostova",
            status: "Pick-Up",
            duration: "40m",
            lens: "28mm Large Format",
            notes: "Shoot magic-hour plate with ND 1.8 pull to ND 0.6 as valley shadows close."
        ),
        SlateScheduleRow(
            id: "SC-22B",
            scene: "Subterranean Canal Echo Test",
            location: "INT. DRAINAGE TUNNEL — NIGHT",
            setup: "Handheld",
            cast: "Ren Watanabe, Marcus Vance",
            status: "Standby",
            duration: "50m",
            lens: "35mm Large Format",
            notes: "Practical headlamp bounce off wet copper ore wall; monitor 18dB reverb decay."
        ),
        SlateScheduleRow(
            id: "SC-22C",
            scene: "Final Beacon Power-Down",
            location: "INT. NORTH LIGHTHOUSE — DAWN",
            setup: "Dolly Push-In",
            cast: "Astrid Nørgaard, Elinor Vance",
            status: "Up Next",
            duration: "1h 00m",
            lens: "50mm Master",
            notes: "Practical breaker drop shifts exposure 3 stops to cold blue dawn; hold 6 seconds post-cut."
        ),
    ]

    // MARK: - Default Reorderable Storyboard (Salt & Static, Reel 2)

    static let defaultStoryboard: [SlateStoryboardShot] = [
        SlateStoryboardShot(
            id: "shot-r2-01",
            code: "R2-01",
            title: "Fogbank Pier Establisher",
            framing: "Wide · 24mm · Low Dolly",
            durationSeconds: 14
        ),
        SlateStoryboardShot(
            id: "shot-r2-02",
            code: "R2-02",
            title: "Maren Unlocks Radio Hut",
            framing: "Medium · 40mm · Handheld",
            durationSeconds: 9
        ),
        SlateStoryboardShot(
            id: "shot-r2-03",
            code: "R2-03",
            title: "Oscilloscope Needle Spike",
            framing: "Insert · 100mm Macro",
            durationSeconds: 5
        ),
        SlateStoryboardShot(
            id: "shot-r2-04",
            code: "R2-04",
            title: "Lantern Flicker Over Chart",
            framing: "Close-Up · 50mm · T2.0",
            durationSeconds: 8
        ),
        SlateStoryboardShot(
            id: "shot-r2-05",
            code: "R2-05",
            title: "Harbor Blackout Horizon",
            framing: "Extreme Wide · 28mm · Crane",
            durationSeconds: 18
        ),
        SlateStoryboardShot(
            id: "shot-r2-06",
            code: "R2-06",
            title: "Beacon Signal Fade to Tape Hiss",
            framing: "Tight Two-Shot · 75mm",
            durationSeconds: 11
        ),
    ]

    // MARK: - Deterministic 10,000-Shot Archive Search

    private static let archiveFilmSlugs = [
        "salt-and-static",
        "night-train-valencia",
        "the-glass-orchard",
        "copper-frequency",
    ]

    private static let archiveFilmTitlesLower = [
        "salt & static",
        "night train to valencia",
        "the glass orchard",
        "copper frequency",
    ]

    private static let archiveFormats = [
        "35mm",
        "Anamorphic 35mm",
        "35mm · 1.66:1",
        "65mm Digital",
    ]

    private static let archiveFormatsLower = [
        "35mm",
        "anamorphic 35mm",
        "35mm · 1.66:1",
        "65mm digital",
    ]

    private static let archiveScenes = [
        // Film 0: Salt & Static
        "Storm Pier Arrival",
        "Radio Booth Frequency Sweep",
        "Lighthouse Stairwell Ascent",
        "Harbor Breakwater Wide",
        "Wheelhouse Barograph Study",
        // Film 1: Night Train to Valencia
        "Sleeper Berth Nitrate Check",
        "Zaragoza Platform Departure",
        "Corridor Film Can Handoff",
        "Dining Car Sodium Reflections",
        "Valencia Dawn Arrival",
        // Film 2: The Glass Orchard
        "Conservatory Dawn Mist",
        "Heirloom Citrus Tag Macro",
        "Frost Glass Auction Notice",
        "Seed Vault Inventory",
        "Winter Bloom Time-Lapse",
        // Film 3: Copper Frequency
        "Smelter Silo Contact-Mic Rig",
        "Copper Canyon Dusk Wide",
        "Subterranean Canal Echo",
        "Resonance Array Calibration",
        "Slag Heap Acoustic Sweep",
    ]

    private static let archiveScenesLower: [String] = archiveScenes.map { $0.lowercased() }

    private static let archiveSetups = [
        "Dolly Track · 40mm",
        "Handheld · 35mm",
        "Crane 18ft · 24mm",
        "Steadicam · 50mm",
        "Static Sticks · 75mm",
        "Macro Rail · 100mm",
        "Low-Angle Rig · 28mm",
        "Gimbal Push · 32mm",
    ]

    private static let archiveSetupsLower: [String] = archiveSetups.map { $0.lowercased() }

    private static let archiveCategories = ["selects", "vfx", "sound", "standard"]

    private static let archiveStatuses = [
        "Circle Take",
        "VFX Plate",
        "Sync Sound",
        "Logged Daily",
    ]

    private static let archiveStatusesLower: [String] = archiveStatuses.map { $0.lowercased() }

    private static let archiveTagSets: [[String]] = [
        ["circle-take", "print", "director-select"],
        ["vfx-plate", "clean-plate", "roto"],
        ["wild-track", "room-tone", "boom"],
        ["daily", "camera-a", "logged"],
    ]

    private static let archiveTagStringsLower: [String] = archiveTagSets.map {
        $0.joined(separator: " ").lowercased()
    }

    private struct ArchiveTokenMatcher {
        let filmMask: [Bool]
        let sceneMask: [Bool]
        let setupMask: [Bool]
        let categoryMask: [Bool]
        let canMatchCode: Bool
        let codeNeedle: [UInt8]
        let hasAnyMetadataMatch: Bool

        init(token: String) {
            let filmMatches = (0..<4).map { idx in
                SlateCatalog.archiveFilmSlugs[idx].contains(token)
                    || SlateCatalog.archiveFilmTitlesLower[idx].contains(token)
                    || SlateCatalog.archiveFormatsLower[idx].contains(token)
            }
            let sceneMatches = SlateCatalog.archiveScenesLower.map { $0.contains(token) }
            let setupMatches = SlateCatalog.archiveSetupsLower.map { $0.contains(token) }
            let categoryMatches = (0..<4).map { idx in
                SlateCatalog.archiveCategories[idx].contains(token)
                    || SlateCatalog.archiveStatusesLower[idx].contains(token)
                    || SlateCatalog.archiveTagStringsLower[idx].contains(token)
            }
            let utf8Bytes = Array(token.utf8)
            let codeCompatible = !utf8Bytes.isEmpty && utf8Bytes.count <= 13 && utf8Bytes.allSatisfy { byte in
                (byte >= 48 && byte <= 57) // 0-9
                    || byte == 45 // -
                    || byte == 114 // r
                    || byte == 115 // s
                    || byte == 116 // t
            }
            self.filmMask = filmMatches
            self.sceneMask = sceneMatches
            self.setupMask = setupMatches
            self.categoryMask = categoryMatches
            self.canMatchCode = codeCompatible
            self.codeNeedle = codeCompatible ? utf8Bytes : []
            self.hasAnyMetadataMatch =
                filmMatches.contains(true)
                || sceneMatches.contains(true)
                || setupMatches.contains(true)
                || categoryMatches.contains(true)
        }
    }

    /// Searches the deterministic 10,000-shot studio archive (`R01-S001-T01` .. `R10-S1000-T10`)
    /// with case-insensitive query matching and category scope filtering (`all`, `selects`, `vfx`, `sound`).
    static func archiveShots(
        query: String,
        scope: String,
        limit: Int
    ) -> (totalMatches: Int, items: [SlateArchiveShot]) {
        let clampedLimit = max(0, limit)
        let normalizedScope = scope.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let requiredCategoryIndex: Int?
        switch normalizedScope {
        case "", "all":
            requiredCategoryIndex = nil
        case "selects":
            requiredCategoryIndex = 0
        case "vfx":
            requiredCategoryIndex = 1
        case "sound":
            requiredCategoryIndex = 2
        case "standard":
            requiredCategoryIndex = 3
        default:
            return (0, [])
        }

        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if trimmedQuery.isEmpty {
            return archiveShotsWithoutQuery(
                requiredCategoryIndex: requiredCategoryIndex,
                limit: clampedLimit
            )
        }

        let tokens = trimmedQuery.split(whereSeparator: \.isWhitespace).map(String.init)
        let matchers = tokens.map(ArchiveTokenMatcher.init(token:))
        for matcher in matchers where !matcher.hasAnyMetadataMatch && !matcher.canMatchCode {
            return (0, [])
        }

        let needsCodeCheck = matchers.contains(where: \.canMatchCode)
        var totalMatches = 0
        var items: [SlateArchiveShot] = []
        items.reserveCapacity(min(clampedLimit, 128))

        withUnsafeTemporaryAllocation(of: UInt8.self, capacity: 13) { codeBuffer in
            for index in 0..<totalArchiveCount {
                let categoryIndex = archiveCategoryIndex(for: index)
                if let required = requiredCategoryIndex, categoryIndex != required {
                    continue
                }

                let sceneGroup = index / 10
                let filmIndex = sceneGroup & 3
                let sceneIndex = filmIndex * 5 + ((index / 40) % 5)
                let setupIndex = (sceneGroup + index) & 7

                var codeLength = 0
                var allTokensMatched = true

                for matcher in matchers {
                    let metadataMatched =
                        matcher.filmMask[filmIndex]
                        || matcher.sceneMask[sceneIndex]
                        || matcher.setupMask[setupIndex]
                        || matcher.categoryMask[categoryIndex]
                    if metadataMatched {
                        continue
                    }
                    guard matcher.canMatchCode, needsCodeCheck else {
                        allTokensMatched = false
                        break
                    }
                    if codeLength == 0 {
                        codeLength = writeLowercasedShotCode(for: index, into: codeBuffer)
                    }
                    if !codeBufferContains(codeBuffer, length: codeLength, needle: matcher.codeNeedle) {
                        allTokensMatched = false
                        break
                    }
                }

                if allTokensMatched {
                    totalMatches += 1
                    if items.count < clampedLimit {
                        items.append(makeArchiveShot(at: index))
                    }
                }
            }
        }

        return (totalMatches, items)
    }

    private static func archiveShotsWithoutQuery(
        requiredCategoryIndex: Int?,
        limit: Int
    ) -> (totalMatches: Int, items: [SlateArchiveShot]) {
        var items: [SlateArchiveShot] = []
        items.reserveCapacity(min(limit, 128))

        guard let required = requiredCategoryIndex else {
            let count = min(limit, totalArchiveCount)
            for index in 0..<count {
                items.append(makeArchiveShot(at: index))
            }
            return (totalArchiveCount, items)
        }

        // Each 10-take cycle has an exact fixed count: 2 selects, 2 vfx, 2 sound, 4 standard.
        let perTen = required == 3 ? 4 : 2
        let totalMatches = (totalArchiveCount / 10) * perTen

        if limit > 0 {
            for index in 0..<totalArchiveCount where archiveCategoryIndex(for: index) == required {
                items.append(makeArchiveShot(at: index))
                if items.count == limit {
                    break
                }
            }
        }
        return (totalMatches, items)
    }

    private static func archiveCategoryIndex(for index: Int) -> Int {
        switch index % 10 {
        case 0, 3:
            return 0 // selects
        case 1, 6:
            return 1 // vfx
        case 2, 7:
            return 2 // sound
        default:
            return 3 // standard
        }
    }

    private static func writeLowercasedShotCode(
        for index: Int,
        into buffer: UnsafeMutableBufferPointer<UInt8>
    ) -> Int {
        let reel = (index / 1_000) + 1
        let sceneNumber = (index / 10) + 1
        let take = (index % 10) + 1
        let zero: UInt8 = 48

        buffer[0] = 114 // r
        buffer[1] = zero + UInt8(reel / 10)
        buffer[2] = zero + UInt8(reel % 10)
        buffer[3] = 45 // -
        buffer[4] = 115 // s

        if sceneNumber < 1_000 {
            buffer[5] = zero + UInt8(sceneNumber / 100)
            buffer[6] = zero + UInt8((sceneNumber / 10) % 10)
            buffer[7] = zero + UInt8(sceneNumber % 10)
            buffer[8] = 45 // -
            buffer[9] = 116 // t
            buffer[10] = zero + UInt8(take / 10)
            buffer[11] = zero + UInt8(take % 10)
            return 12
        }

        buffer[5] = 49 // 1
        buffer[6] = zero
        buffer[7] = zero
        buffer[8] = zero
        buffer[9] = 45 // -
        buffer[10] = 116 // t
        buffer[11] = zero + UInt8(take / 10)
        buffer[12] = zero + UInt8(take % 10)
        return 13
    }

    private static func codeBufferContains(
        _ buffer: UnsafeMutableBufferPointer<UInt8>,
        length: Int,
        needle: [UInt8]
    ) -> Bool {
        let needleCount = needle.count
        guard needleCount > 0, needleCount <= length else { return false }
        let first = needle[0]
        let maxStart = length - needleCount
        for start in 0...maxStart {
            if buffer[start] != first { continue }
            var matched = true
            for offset in 1..<needleCount where buffer[start + offset] != needle[offset] {
                matched = false
                break
            }
            if matched { return true }
        }
        return false
    }

    private static func makeArchiveShot(at index: Int) -> SlateArchiveShot {
        let reel = (index / 1_000) + 1
        let sceneNumber = (index / 10) + 1
        let take = (index % 10) + 1

        let reelText = reel < 10 ? "0\(reel)" : "\(reel)"
        let sceneText: String
        if sceneNumber < 10 {
            sceneText = "00\(sceneNumber)"
        }
        else if sceneNumber < 100 {
            sceneText = "0\(sceneNumber)"
        }
        else {
            sceneText = "\(sceneNumber)"
        }
        let takeText = take < 10 ? "0\(take)" : "\(take)"
        let code = "R\(reelText)-S\(sceneText)-T\(takeText)"

        let sceneGroup = index / 10
        let filmIndex = sceneGroup & 3
        let sceneIndex = filmIndex * 5 + ((index / 40) % 5)
        let setupIndex = (sceneGroup + index) & 7
        let categoryIndex = archiveCategoryIndex(for: index)

        return SlateArchiveShot(
            id: code,
            code: code,
            filmSlug: archiveFilmSlugs[filmIndex],
            scene: archiveScenes[sceneIndex],
            setup: archiveSetups[setupIndex],
            format: archiveFormats[filmIndex],
            category: archiveCategories[categoryIndex],
            tags: archiveTagSets[categoryIndex],
            status: archiveStatuses[categoryIndex]
        )
    }

    // MARK: - VML & Subtree Helpers

    /// Escapes text or attribute values for safe interpolation into VML markup.
    static func vmlEscape(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    /// Normalizes a hex color string (e.g. `#2E4A62`) for safe interpolation into VML and VSS values.
    static func sanitizedHex(_ raw: String, fallback: String = "#2E4A62") -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("#") else { return fallback }
        let hexDigits = trimmed.dropFirst()
        guard (hexDigits.count == 3 || hexDigits.count == 4 || hexDigits.count == 6 || hexDigits.count == 8),
              hexDigits.allSatisfy(\.isHexDigit)
        else {
            return fallback
        }
        return trimmed.uppercased()
    }

    /// Finds an element node in `root` by its exact case-sensitive `id` attribute iteratively.
    static func findElement(withID id: String, in root: FyreSubtreeNode) -> FyreSubtreeNode? {
        var stack: [FyreSubtreeNode] = [root]
        while let current = stack.popLast() {
            if current.kind == .element && current.attributes["id"] == id {
                return current
            }
            for child in current.children.reversed() {
                stack.append(child)
            }
        }
        return nil
    }

    /// Finds a node in `root` by its engine-assigned `FyreNodeID` iteratively.
    static func findNode(withID id: FyreNodeID, in root: FyreSubtreeNode) -> FyreSubtreeNode? {
        var stack: [FyreSubtreeNode] = [root]
        while let current = stack.popLast() {
            if current.id == id {
                return current
            }
            for child in current.children.reversed() {
                stack.append(child)
            }
        }
        return nil
    }
}
