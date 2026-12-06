import Foundation

enum FieldUnitSystem: String, CaseIterable, Identifiable, Codable, Sendable {
    case metric
    case imperial

    var id: String { rawValue }

    var label: String {
        switch self {
        case .metric: return "m · km/h"
        case .imperial: return "ft · mph"
        }
    }

    var distanceUnit: String {
        switch self {
        case .metric: return "m"
        case .imperial: return "ft"
        }
    }

    var speedUnit: String {
        switch self {
        case .metric: return "km/h"
        case .imperial: return "mph"
        }
    }

    func metersToDisplay(_ meters: Double) -> Double {
        switch self {
        case .metric: return meters
        case .imperial: return meters * 3.280839895
        }
    }

    func displayToMeters(_ value: Double) -> Double {
        switch self {
        case .metric: return value
        case .imperial: return value / 3.280839895
        }
    }

    func kphToDisplay(_ kph: Double) -> Double {
        switch self {
        case .metric: return kph
        case .imperial: return kph * 0.621371192
        }
    }

    func displayToKph(_ value: Double) -> Double {
        switch self {
        case .metric: return value
        case .imperial: return value / 0.621371192
        }
    }

    func formatDistance(_ meters: Double?) -> String {
        guard let meters, meters.isFinite else { return "∞" }
        switch self {
        case .metric:
            if meters < 1.0 {
                return "\(Int((meters * 100.0).rounded())) cm"
            } else if meters < 10.0 {
                return String(format: "%.2f m", meters)
            } else if meters < 100.0 {
                return String(format: "%.1f m", meters)
            } else {
                return "\(Int(meters.rounded())) m"
            }
        case .imperial:
            let feet = metersToDisplay(meters)
            if feet < 2.0 {
                return "\(Int((feet * 12.0).rounded())) in"
            } else if feet < 15.0 {
                return String(format: "%.1f ft", feet)
            } else {
                return "\(Int(feet.rounded())) ft"
            }
        }
    }

    func formatSpeed(_ kph: Double) -> String {
        "\(Int(kphToDisplay(kph).rounded())) \(speedUnit)"
    }
}

enum FieldCalculatorTab: String, CaseIterable, Identifiable, Codable, Sendable {
    case panning
    case framing
    case dof
    case ndTimer
    case handheldAstro

    var id: String { rawValue }

    var title: String {
        switch self {
        case .panning: return "Panning"
        case .framing: return "Framing"
        case .dof: return "DoF"
        case .ndTimer: return "ND Timer"
        case .handheldAstro: return "Astro & IBIS"
        }
    }

    var symbol: String {
        switch self {
        case .panning: return "speedometer"
        case .framing: return "viewfinder"
        case .dof: return "camera.aperture"
        case .ndTimer: return "timer"
        case .handheldAstro: return "sparkles"
        }
    }
}

enum TeleconverterOption: Double, CaseIterable, Identifiable, Codable, Sendable {
    case none = 1.0
    case tc14 = 1.4
    case tc20 = 2.0

    var id: Double { rawValue }

    var label: String {
        switch self {
        case .none: return "None (1×)"
        case .tc14: return "1.4× TC (+1 stop)"
        case .tc20: return "2× TC (+2 stops)"
        }
    }

    var shortLabel: String {
        switch self {
        case .none: return "1×"
        case .tc14: return "1.4×"
        case .tc20: return "2×"
        }
    }

    var stopLoss: Double {
        switch self {
        case .none: return 0
        case .tc14: return 1
        case .tc20: return 2
        }
    }

    var apertureMultiplier: Double {
        switch self {
        case .none: return 1.0
        case .tc14: return 1.414213562
        case .tc20: return 2.0
        }
    }

    static func closest(to multiplier: Double) -> TeleconverterOption {
        allCases.min { abs($0.rawValue - multiplier) < abs($1.rawValue - multiplier) } ?? .none
    }
}

struct SensorFormatProfile: Equatable, Hashable, Sendable {
    let name: String
    let widthMM: Double
    let heightMM: Double
    let cropFactor: Double
    let circleOfConfusionMM: Double
    let supportsAPSCMode: Bool

    var aspectRatioWidthOverHeight: Double {
        widthMM / max(0.1, heightMM)
    }

    func pixelPitchMicrons(megapixels: Double) -> Double {
        let pixels = max(100_000.0, megapixels * 1_000_000.0)
        let areaMM2 = widthMM * heightMM
        let pixelSizeMM = sqrt(areaMM2 / pixels)
        return pixelSizeMM * 1000.0
    }

    static func resolve(from rawFormat: String, apscCropMode: Bool = false) -> SensorFormatProfile {
        let lower = rawFormat.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        if lower.isEmpty || lower.contains("full") {
            if apscCropMode {
                return SensorFormatProfile(
                    name: "Full-Frame (APS-C Crop)",
                    widthMM: 23.5,
                    heightMM: 15.6,
                    cropFactor: 1.53,
                    circleOfConfusionMM: 0.020,
                    supportsAPSCMode: true
                )
            }
            return SensorFormatProfile(
                name: "Full-Frame",
                widthMM: 36.0,
                heightMM: 24.0,
                cropFactor: 1.0,
                circleOfConfusionMM: 0.030,
                supportsAPSCMode: true
            )
        }

        if lower.contains("aps-c") || lower.contains("apsc") || lower.contains("super35") {
            return SensorFormatProfile(
                name: "APS-C",
                widthMM: 23.5,
                heightMM: 15.6,
                cropFactor: 1.53,
                circleOfConfusionMM: 0.020,
                supportsAPSCMode: false
            )
        }

        if lower.contains("micro four") || lower.contains("mft") || lower.contains("4/3") {
            return SensorFormatProfile(
                name: "Micro Four Thirds",
                widthMM: 17.3,
                heightMM: 13.0,
                cropFactor: 2.0,
                circleOfConfusionMM: 0.015,
                supportsAPSCMode: false
            )
        }

        if lower.contains("medium") || lower.contains("gfx") {
            return SensorFormatProfile(
                name: "Medium Format",
                widthMM: 43.8,
                heightMM: 32.9,
                cropFactor: 0.79,
                circleOfConfusionMM: 0.038,
                supportsAPSCMode: false
            )
        }

        if lower.contains("1/1.1") {
            return SensorFormatProfile(
                name: "1/1.1-inch Square CMOS",
                widthMM: 11.8,
                heightMM: 11.8,
                cropFactor: 2.59,
                circleOfConfusionMM: 0.0115,
                supportsAPSCMode: false
            )
        }

        if lower.contains("1/1.3") {
            return SensorFormatProfile(
                name: "1/1.3-inch CMOS",
                widthMM: 9.6,
                heightMM: 7.2,
                cropFactor: 3.60,
                circleOfConfusionMM: 0.0083,
                supportsAPSCMode: false
            )
        }

        if lower.contains("1/1.7") {
            return SensorFormatProfile(
                name: "1/1.7-inch CMOS",
                widthMM: 7.6,
                heightMM: 5.7,
                cropFactor: 4.55,
                circleOfConfusionMM: 0.0066,
                supportsAPSCMode: false
            )
        }

        if lower.contains("1/2.3") {
            return SensorFormatProfile(
                name: "1/2.3-inch CMOS",
                widthMM: 6.17,
                heightMM: 4.55,
                cropFactor: 5.64,
                circleOfConfusionMM: 0.0053,
                supportsAPSCMode: false
            )
        }

        if lower.contains("1-inch") || lower.contains("1\"") || lower.contains("1.0-inch") {
            return SensorFormatProfile(
                name: "1-inch CMOS",
                widthMM: 13.2,
                heightMM: 8.8,
                cropFactor: 2.73,
                circleOfConfusionMM: 0.011,
                supportsAPSCMode: false
            )
        }

        return SensorFormatProfile(
            name: "Full-Frame",
            widthMM: 36.0,
            heightMM: 24.0,
            cropFactor: 1.0,
            circleOfConfusionMM: 0.030,
            supportsAPSCMode: true
        )
    }

    static func effectiveMegapixels(
        bodyMegapixels: Double,
        sensorFormat: String,
        apscCropMode: Bool
    ) -> Double {
        let baseMP = max(1.0, bodyMegapixels)
        guard apscCropMode, resolve(from: sensorFormat, apscCropMode: false).supportsAPSCMode else {
            return baseMP
        }
        let areaFraction = (23.5 * 15.6) / (36.0 * 24.0)
        return max(1.0, baseMP * areaFraction)
    }
}

enum OpticsGearSource: String, Hashable, Sendable {
    case checklist = "Checklist"
    case locker = "Gear Locker"
    case database = "Gear Database"
    case custom = "Custom"
}

struct OpticsKitCamera: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let brand: String
    let sensorFormat: String
    let megapixels: Double
    let stabilizationStops: Double
    let mountSystem: String
    let source: OpticsGearSource

    init(
        id: String,
        name: String,
        brand: String,
        sensorFormat: String,
        megapixels: Double,
        stabilizationStops: Double,
        mountSystem: String,
        source: OpticsGearSource
    ) {
        self.id = id
        self.name = name
        self.brand = brand
        self.sensorFormat = sensorFormat.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Full-Frame" : sensorFormat
        self.megapixels = max(1.0, megapixels)
        self.stabilizationStops = max(0.0, stabilizationStops)
        self.mountSystem = mountSystem
        self.source = source
    }

    init(from entry: GearChecklistEntry, source: OpticsGearSource = .checklist) {
        self.init(
            id: "entry-\(entry.id.uuidString)",
            name: entry.name,
            brand: entry.brand,
            sensorFormat: entry.specs.sensorFormat,
            megapixels: entry.specs.megapixels ?? 24.0,
            stabilizationStops: entry.specs.stabilizationStops ?? 0.0,
            mountSystem: entry.specs.mountSystem,
            source: source
        )
    }

    init(from item: GearItem) {
        self.init(
            id: "locker-\(item.id.uuidString)",
            name: item.name,
            brand: item.brand,
            sensorFormat: item.specs.sensorFormat,
            megapixels: item.specs.megapixels ?? 24.0,
            stabilizationStops: item.specs.stabilizationStops ?? 0.0,
            mountSystem: item.specs.mountSystem,
            source: .locker
        )
    }

    init(from catalog: GearCatalogEntry) {
        self.init(
            id: "db-\(catalog.id.uuidString)",
            name: catalog.name,
            brand: catalog.brand,
            sensorFormat: catalog.specs.sensorFormat,
            megapixels: catalog.specs.megapixels ?? 24.0,
            stabilizationStops: catalog.specs.stabilizationStops ?? 0.0,
            mountSystem: catalog.specs.mountSystem,
            source: .database
        )
    }
}

struct OpticsKitLens: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let brand: String
    let focalLengthMinMM: Double
    let focalLengthMaxMM: Double
    let maxApertureWide: Double
    let maxApertureTele: Double
    let hasOSS: Bool
    let minFocusDistanceMeters: Double
    let mountSystem: String
    let source: OpticsGearSource

    var isZoom: Bool {
        focalLengthMaxMM > focalLengthMinMM + 0.5
    }

    func minAperture(at focalMM: Double) -> Double {
        guard isZoom, maxApertureTele > maxApertureWide else {
            return maxApertureWide
        }
        let span = max(1.0, focalLengthMaxMM - focalLengthMinMM)
        let t = min(1.0, max(0.0, (focalMM - focalLengthMinMM) / span))
        return maxApertureWide + (maxApertureTele - maxApertureWide) * t
    }

    var focalSummary: String {
        if isZoom {
            return "\(Int(focalLengthMinMM.rounded()))–\(Int(focalLengthMaxMM.rounded()))mm"
        }
        return "\(Int(focalLengthMinMM.rounded()))mm"
    }

    init(
        id: String,
        name: String,
        brand: String,
        focalLengthMinMM: Double,
        focalLengthMaxMM: Double,
        maxApertureWide: Double,
        maxApertureTele: Double,
        hasOSS: Bool,
        minFocusDistanceMeters: Double,
        mountSystem: String,
        source: OpticsGearSource
    ) {
        let minF = max(8.0, focalLengthMinMM)
        let maxF = max(minF, focalLengthMaxMM)
        let wideA = max(0.7, maxApertureWide)
        let teleA = max(wideA, maxApertureTele)
        self.id = id
        self.name = name
        self.brand = brand
        self.focalLengthMinMM = minF
        self.focalLengthMaxMM = maxF
        self.maxApertureWide = wideA
        self.maxApertureTele = teleA
        self.hasOSS = hasOSS
        self.minFocusDistanceMeters = max(0.1, minFocusDistanceMeters)
        self.mountSystem = mountSystem
        self.source = source
    }

    init(from entry: GearChecklistEntry, source: OpticsGearSource = .checklist) {
        let minF = entry.specs.focalLengthMinMM ?? 50.0
        let maxF = max(minF, entry.specs.focalLengthMaxMM ?? minF)
        let wideA = entry.specs.maxApertureWide ?? 2.8
        let teleA = max(wideA, entry.specs.maxApertureTele ?? wideA)
        self.init(
            id: "entry-\(entry.id.uuidString)",
            name: entry.name,
            brand: entry.brand,
            focalLengthMinMM: minF,
            focalLengthMaxMM: maxF,
            maxApertureWide: wideA,
            maxApertureTele: teleA,
            hasOSS: entry.specs.opticalStabilization ?? false,
            minFocusDistanceMeters: entry.specs.minFocusDistanceMeters ?? 0.3,
            mountSystem: entry.specs.mountSystem,
            source: source
        )
    }

    init(from item: GearItem) {
        let minF = item.specs.focalLengthMinMM ?? 50.0
        let maxF = max(minF, item.specs.focalLengthMaxMM ?? minF)
        let wideA = item.specs.maxApertureWide ?? 2.8
        let teleA = max(wideA, item.specs.maxApertureTele ?? wideA)
        self.init(
            id: "locker-\(item.id.uuidString)",
            name: item.name,
            brand: item.brand,
            focalLengthMinMM: minF,
            focalLengthMaxMM: maxF,
            maxApertureWide: wideA,
            maxApertureTele: teleA,
            hasOSS: item.specs.opticalStabilization ?? false,
            minFocusDistanceMeters: item.specs.minFocusDistanceMeters ?? 0.3,
            mountSystem: item.specs.mountSystem,
            source: .locker
        )
    }

    init(from catalog: GearCatalogEntry) {
        let minF = catalog.specs.focalLengthMinMM ?? 50.0
        let maxF = max(minF, catalog.specs.focalLengthMaxMM ?? minF)
        let wideA = catalog.specs.maxApertureWide ?? 2.8
        let teleA = max(wideA, catalog.specs.maxApertureTele ?? wideA)
        self.init(
            id: "db-\(catalog.id.uuidString)",
            name: catalog.name,
            brand: catalog.brand,
            focalLengthMinMM: minF,
            focalLengthMaxMM: maxF,
            maxApertureWide: wideA,
            maxApertureTele: teleA,
            hasOSS: catalog.specs.opticalStabilization ?? false,
            minFocusDistanceMeters: catalog.specs.minFocusDistanceMeters ?? 0.3,
            mountSystem: catalog.specs.mountSystem,
            source: .database
        )
    }
}

struct DepthOfFieldResult: Equatable, Sendable {
    let hyperfocalMeters: Double
    let nearLimitMeters: Double
    let farLimitMeters: Double?
    let totalDepthMeters: Double?
    let inFrontPercent: Double?
    let behindPercent: Double?
    let circleOfConfusionMM: Double
    let diffractionStartFStop: Double
    let isDiffractionLimited: Bool
}

enum PanningDifficulty: String, Hashable, Sendable {
    case easy = "Easy Pan"
    case moderate = "Classic Pan"
    case challenging = "Fast Sweep"
    case extreme = "Whip Pan"
}

struct PanningResult: Equatable, Sendable {
    let transverseSpeedMS: Double
    let angularVelocityDegPerSec: Double
    let difficulty: PanningDifficulty
    let artisticPanSeconds: Double
    let sweetSpotPanSeconds: Double
    let safePanSeconds: Double
    let motionFreezeSeconds: Double
    let carTravelDuringSweetSpotMeters: Double
}

enum SubjectPreset: String, CaseIterable, Identifiable, Hashable, Sendable {
    case f1Car
    case gt3Car
    case hypercar
    case rallyTouring
    case motorcycle
    case personFullBody
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .f1Car: return "F1 Car"
        case .gt3Car: return "GT3 / Cup"
        case .hypercar: return "Hypercar / LMDh"
        case .rallyTouring: return "Touring / Rally"
        case .motorcycle: return "Motorcycle"
        case .personFullBody: return "Person (Full)"
        case .custom: return "Custom"
        }
    }

    var shortLabel: String {
        switch self {
        case .f1Car: return "F1"
        case .gt3Car: return "GT3"
        case .hypercar: return "Hypercar"
        case .rallyTouring: return "Touring"
        case .motorcycle: return "Moto"
        case .personFullBody: return "Person"
        case .custom: return "Custom"
        }
    }

    var lengthMeters: Double {
        switch self {
        case .f1Car: return 5.6
        case .gt3Car: return 4.6
        case .hypercar: return 5.0
        case .rallyTouring: return 4.3
        case .motorcycle: return 2.1
        case .personFullBody: return 0.55
        case .custom: return 4.5
        }
    }

    var heightMeters: Double {
        switch self {
        case .f1Car: return 1.0
        case .gt3Car: return 1.25
        case .hypercar: return 1.15
        case .rallyTouring: return 1.45
        case .motorcycle: return 1.15
        case .personFullBody: return 1.75
        case .custom: return 1.3
        }
    }

    var frontWidthMeters: Double {
        switch self {
        case .f1Car: return 2.0
        case .gt3Car: return 2.0
        case .hypercar: return 2.0
        case .rallyTouring: return 1.85
        case .motorcycle: return 0.85
        case .personFullBody: return 0.55
        case .custom: return 1.9
        }
    }

    func dimensions(orientation: SubjectOrientation, customWidth: Double, customHeight: Double) -> (width: Double, height: Double) {
        guard self != .custom else {
            return (max(0.2, customWidth), max(0.2, customHeight))
        }
        switch orientation {
        case .sideProfile:
            return (lengthMeters, heightMeters)
        case .frontThreeQuarter:
            if self == .personFullBody {
                return (frontWidthMeters, heightMeters)
            }
            let apparentWidth = lengthMeters * 0.65 + frontWidthMeters * 0.72
            return (apparentWidth, heightMeters * 1.05)
        }
    }
}

enum SubjectOrientation: String, CaseIterable, Identifiable, Hashable, Sendable {
    case sideProfile = "Side Profile"
    case frontThreeQuarter = "3/4 Front"

    var id: String { rawValue }
}

enum FrameOrientation: String, CaseIterable, Identifiable, Hashable, Sendable {
    case landscape = "Landscape"
    case portrait = "Portrait"

    var id: String { rawValue }
}

enum FramingVerdict: String, Hashable, Sendable {
    case tooWide = "Too Wide"
    case environmental = "Environmental"
    case ideal = "Ideal Fill"
    case tight = "Tight Framing"
    case clipped = "Subject Clipped"
}

struct FramingResult: Equatable, Sendable {
    let horizontalFoVDeg: Double
    let verticalFoVDeg: Double
    let frameWidthMeters: Double
    let frameHeightMeters: Double
    let widthFillPercent: Double
    let heightFillPercent: Double
    let recommendedFocalMMFor70Percent: Double
    let verdict: FramingVerdict
}

enum NDFilterPreset: Int, CaseIterable, Identifiable, Hashable, Sendable {
    case nd2 = 1
    case nd4 = 2
    case nd8 = 3
    case nd16 = 4
    case nd64 = 6
    case nd1000 = 10
    case nd32000 = 15

    var id: Int { rawValue }

    var stops: Double { Double(rawValue) }

    var shortLabel: String {
        switch self {
        case .nd2: return "ND2 (+1)"
        case .nd4: return "ND4 (+2)"
        case .nd8: return "ND8 (+3)"
        case .nd16: return "ND16 (+4)"
        case .nd64: return "ND64 (+6)"
        case .nd1000: return "ND1000 (+10)"
        case .nd32000: return "ND32K (+15)"
        }
    }
}

struct NDExposureResult: Equatable, Sendable {
    let baseShutterSeconds: Double
    let totalStops: Double
    let adjustedShutterSeconds: Double
    let requiresBulbMode: Bool
    let formattedDuration: String
}

struct HandheldAstroResult: Equatable, Sendable {
    let effectiveFocal35MM: Double
    let reciprocalHandheldSeconds: Double
    let effectiveStabilizationStops: Double
    let stabilizedHandheldSeconds: Double
    let pixelPitchMicrons: Double
    let npfPinpointSeconds: Double
    let npfSlightTrailSeconds: Double
    let rule500Seconds: Double
}

enum FieldOpticsCalculator {
    static let standardApertureStops: [Double] = [
        1.2, 1.4, 1.8, 2.0, 2.8, 4.0, 5.6, 8.0, 11.0, 16.0, 22.0
    ]

    static let standardShutterSpeeds: [Double] = [
        1.0 / 8000.0, 1.0 / 6400.0, 1.0 / 5000.0, 1.0 / 4000.0, 1.0 / 3200.0,
        1.0 / 2500.0, 1.0 / 2000.0, 1.0 / 1600.0, 1.0 / 1250.0, 1.0 / 1000.0,
        1.0 / 800.0, 1.0 / 640.0, 1.0 / 500.0, 1.0 / 400.0, 1.0 / 320.0,
        1.0 / 250.0, 1.0 / 200.0, 1.0 / 160.0, 1.0 / 125.0, 1.0 / 100.0,
        1.0 / 80.0, 1.0 / 60.0, 1.0 / 50.0, 1.0 / 40.0, 1.0 / 30.0,
        1.0 / 25.0, 1.0 / 20.0, 1.0 / 15.0, 1.0 / 13.0, 1.0 / 10.0,
        1.0 / 8.0, 1.0 / 6.0, 1.0 / 5.0, 0.25, 1.0 / 3.0, 0.4, 0.5,
        0.6, 0.8, 1.0, 1.3, 1.6, 2.0, 2.5, 3.2, 4.0, 5.0, 6.0,
        8.0, 10.0, 13.0, 15.0, 20.0, 25.0, 30.0
    ]

    static func nearestStandardShutter(to seconds: Double) -> Double {
        let clamped = max(standardShutterSpeeds.first!, min(standardShutterSpeeds.last!, seconds))
        let targetLog = log2(clamped)
        return standardShutterSpeeds.min {
            abs(log2($0) - targetLog) < abs(log2($1) - targetLog)
        } ?? clamped
    }

    static func formatShutterSpeed(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "—" }
        if seconds >= 60.0 {
            return formatBulbDuration(seconds)
        }
        if seconds >= 0.95 {
            if abs(seconds - seconds.rounded()) < 0.08 {
                return "\(Int(seconds.rounded()))s"
            }
            return String(format: "%.1fs", seconds)
        }
        if seconds >= 0.29 {
            return String(format: "%.1fs", seconds)
        }
        let denominator = max(1, Int((1.0 / seconds).rounded()))
        return "1/\(denominator)s"
    }

    static func formatBulbDuration(_ totalSeconds: Double) -> String {
        let clamped = max(0, Int(totalSeconds.rounded()))
        let hours = clamped / 3600
        let minutes = (clamped % 3600) / 60
        let secs = clamped % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        if minutes > 0 {
            return String(format: "%dm %02ds", minutes, secs)
        }
        return "\(secs)s"
    }

    static func formatAperture(_ fStop: Double) -> String {
        let absVal = max(0.7, fStop)
        if absVal >= 10.0 || abs(absVal - absVal.rounded()) < 0.05 {
            return String(format: "f/%.0f", absVal)
        }
        return String(format: "f/%.1f", absVal)
    }

    // MARK: - Depth of Field & Hyperfocal

    static func calculateDepthOfField(
        focalLengthMM: Double,
        aperture: Double,
        focusDistanceMeters: Double,
        sensor: SensorFormatProfile,
        megapixels: Double = 24.0
    ) -> DepthOfFieldResult {
        let f = max(5.0, focalLengthMM)
        let n = max(0.7, aperture)
        let coc = max(0.003, sensor.circleOfConfusionMM)
        let focusM = max((f / 1000.0) * 2.5, focusDistanceMeters)
        let sMM = focusM * 1000.0

        let hyperfocalMM = (f * f) / (n * coc) + f
        let nearMM = (hyperfocalMM * sMM) / (hyperfocalMM + (sMM - f))
        let nearM = nearMM / 1000.0

        let denominator = hyperfocalMM - (sMM - f)
        let farM: Double?
        let totalM: Double?
        let inFrontPct: Double?
        let behindPct: Double?

        if denominator <= 0.001 {
            farM = nil
            totalM = nil
            inFrontPct = nil
            behindPct = nil
        } else {
            let computedFar = (hyperfocalMM * sMM) / denominator / 1000.0
            farM = computedFar
            let span = max(0.0, computedFar - nearM)
            totalM = span
            if span > 0.0001 {
                let inFront = min(100.0, max(0.0, ((focusM - nearM) / span) * 100.0))
                inFrontPct = inFront
                behindPct = max(0.0, 100.0 - inFront)
            } else {
                inFrontPct = 50.0
                behindPct = 50.0
            }
        }

        let pixelPitch = sensor.pixelPitchMicrons(megapixels: megapixels)
        let diffractionThreshold = max(8.0, min(22.0, ((pixelPitch * 2.2) / 1.342).rounded()))
        let isDiffractionLimited = n > diffractionThreshold

        return DepthOfFieldResult(
            hyperfocalMeters: hyperfocalMM / 1000.0,
            nearLimitMeters: nearM,
            farLimitMeters: farM,
            totalDepthMeters: totalM,
            inFrontPercent: inFrontPct,
            behindPercent: behindPct,
            circleOfConfusionMM: coc,
            diffractionStartFStop: diffractionThreshold,
            isDiffractionLimited: isDiffractionLimited
        )
    }

    // MARK: - Motorsport Panning & Motion Freeze

    static func calculatePanning(
        speedKPH: Double,
        distanceMeters: Double,
        approachAngleDegrees: Double,
        focalLengthMM: Double,
        sensor: SensorFormatProfile
    ) -> PanningResult {
        let clampedSpeedKPH = max(10.0, speedKPH)
        let vMS = clampedSpeedKPH / 3.6
        let clampedAngleDeg = max(5.0, min(90.0, approachAngleDegrees))
        let sinAngle = sin(clampedAngleDeg * .pi / 180.0)
        let transverseSpeedMS = max(0.5, vMS * sinAngle)

        let clampedDistM = max(2.0, distanceMeters)
        let angularVelocityRadPerSec = transverseSpeedMS / clampedDistM
        let angularVelocityDegPerSec = angularVelocityRadPerSec * (180.0 / .pi)

        let effectiveFocalMM = max(10.0, focalLengthMM * sensor.cropFactor)
        let focalReachScale = max(0.5, effectiveFocalMM / 150.0)
        let rawSweet = 0.55 / max(5.0, angularVelocityDegPerSec * focalReachScale)

        let freezeSeconds = nearestStandardShutter(to: 0.015 / max(1.0, transverseSpeedMS))
        let sweetSeconds = max(freezeSeconds, nearestStandardShutter(to: rawSweet))
        let artisticSeconds = max(sweetSeconds, nearestStandardShutter(to: rawSweet * 2.5))
        let safeSeconds = max(freezeSeconds, min(sweetSeconds, nearestStandardShutter(to: rawSweet * 0.4)))

        let difficulty: PanningDifficulty
        switch angularVelocityDegPerSec {
        case ..<25.0: difficulty = .easy
        case ..<55.0: difficulty = .moderate
        case ..<100.0: difficulty = .challenging
        default: difficulty = .extreme
        }

        let travelMeters = transverseSpeedMS * sweetSeconds

        return PanningResult(
            transverseSpeedMS: transverseSpeedMS,
            angularVelocityDegPerSec: angularVelocityDegPerSec,
            difficulty: difficulty,
            artisticPanSeconds: artisticSeconds,
            sweetSpotPanSeconds: sweetSeconds,
            safePanSeconds: safeSeconds,
            motionFreezeSeconds: freezeSeconds,
            carTravelDuringSweetSpotMeters: travelMeters
        )
    }

    // MARK: - Subject Framing Simulator

    static func calculateFraming(
        focalLengthMM: Double,
        distanceMeters: Double,
        sensor: SensorFormatProfile,
        subjectWidthMeters: Double,
        subjectHeightMeters: Double,
        frameOrientation: FrameOrientation
    ) -> FramingResult {
        let f = max(5.0, focalLengthMM)
        let d = max(0.3, distanceMeters)
        let frameSensorW = frameOrientation == .landscape ? sensor.widthMM : sensor.heightMM
        let frameSensorH = frameOrientation == .landscape ? sensor.heightMM : sensor.widthMM

        let hFoV = 2.0 * atan(frameSensorW / (2.0 * f)) * (180.0 / .pi)
        let vFoV = 2.0 * atan(frameSensorH / (2.0 * f)) * (180.0 / .pi)

        let frameW = d * (frameSensorW / f)
        let frameH = d * (frameSensorH / f)

        let subjW = max(0.1, subjectWidthMeters)
        let subjH = max(0.1, subjectHeightMeters)
        let widthFill = (subjW / max(0.01, frameW)) * 100.0
        let heightFill = (subjH / max(0.01, frameH)) * 100.0
        let dominant = max(widthFill, heightFill)

        let verdict: FramingVerdict
        switch dominant {
        case ..<22.0: verdict = .tooWide
        case ..<45.0: verdict = .environmental
        case ..<82.0: verdict = .ideal
        case ...100.0: verdict = .tight
        default: verdict = .clipped
        }

        let focalForW = (0.70 * frameSensorW * d) / subjW
        let focalForH = (0.75 * frameSensorH * d) / subjH
        let recommendedFocal = max(8.0, min(focalForW, focalForH))

        return FramingResult(
            horizontalFoVDeg: hFoV,
            verticalFoVDeg: vFoV,
            frameWidthMeters: frameW,
            frameHeightMeters: frameH,
            widthFillPercent: widthFill,
            heightFillPercent: heightFill,
            recommendedFocalMMFor70Percent: recommendedFocal,
            verdict: verdict
        )
    }

    // MARK: - ND Filter & Equivalent Exposure

    static func calculateNDExposure(
        baseShutterSeconds: Double,
        totalStops: Double,
        evOffset: Double = 0.0
    ) -> NDExposureResult {
        let clampedBase = max(1.0 / 8000.0, baseShutterSeconds)
        let effectiveStops = totalStops + evOffset
        let rawAdjusted = clampedBase * pow(2.0, effectiveStops)
        let requiresBulb = rawAdjusted > 30.0
        let adjusted = requiresBulb ? rawAdjusted : nearestStandardShutter(to: rawAdjusted)
        let formatted = requiresBulb ? formatBulbDuration(adjusted) : formatShutterSpeed(adjusted)

        return NDExposureResult(
            baseShutterSeconds: clampedBase,
            totalStops: effectiveStops,
            adjustedShutterSeconds: adjusted,
            requiresBulbMode: requiresBulb,
            formattedDuration: formatted
        )
    }

    // MARK: - Handheld Safe Shutter & Astro NPF Rule

    static func calculateHandheldAndAstro(
        focalLengthMM: Double,
        aperture: Double,
        sensor: SensorFormatProfile,
        megapixels: Double,
        bodyIBISStops: Double,
        lensHasOSS: Bool,
        declinationDegrees: Double
    ) -> HandheldAstroResult {
        let f = max(5.0, focalLengthMM)
        let n = max(0.7, aperture)
        let f35 = max(8.0, f * sensor.cropFactor)
        let reciprocal = 1.0 / max(15.0, f35)

        let combinedStab = max(0.0, min(8.0, bodyIBISStops + (lensHasOSS ? (bodyIBISStops > 0 ? 1.0 : 4.5) : 0.0)))
        let stabilized = reciprocal * pow(2.0, combinedStab)

        let pixelPitch = sensor.pixelPitchMicrons(megapixels: megapixels)
        let declClamped = min(80.0, max(0.0, abs(declinationDegrees)))
        let cosDecl = max(0.17, cos(declClamped * .pi / 180.0))

        let npfPinpoint = ((35.0 * n + 30.0 * pixelPitch) / f) / cosDecl
        let npfSlightTrail = npfPinpoint * 2.0
        let rule500 = 500.0 / f35

        return HandheldAstroResult(
            effectiveFocal35MM: f35,
            reciprocalHandheldSeconds: reciprocal,
            effectiveStabilizationStops: combinedStab,
            stabilizedHandheldSeconds: stabilized,
            pixelPitchMicrons: pixelPitch,
            npfPinpointSeconds: npfPinpoint,
            npfSlightTrailSeconds: npfSlightTrail,
            rule500Seconds: rule500
        )
    }

    // MARK: - Gear Catalog / Locker / Checklist Resolution

    static func collectCameras(
        checklist: GearPackingList?,
        inventory: [GearItem],
        catalog: [GearCatalogEntry]
    ) -> [OpticsKitCamera] {
        var result: [OpticsKitCamera] = []
        var seenNames = Set<String>()

        if let checklist {
            for entry in checklist.entries where entry.category == .cameraBody {
                let key = entry.name.lowercased()
                if seenNames.insert("checklist-\(key)").inserted {
                    result.append(OpticsKitCamera(from: entry, source: .checklist))
                }
            }
        }
        for item in inventory where item.category == .cameraBody {
            let key = item.name.lowercased()
            if seenNames.insert("locker-\(key)").inserted {
                result.append(OpticsKitCamera(from: item))
            }
        }
        for entry in catalog where entry.category == .cameraBody {
            let key = entry.name.lowercased()
            if seenNames.insert("db-\(key)").inserted {
                result.append(OpticsKitCamera(from: entry))
            }
        }
        return result
    }

    static func collectLenses(
        checklist: GearPackingList?,
        inventory: [GearItem],
        catalog: [GearCatalogEntry]
    ) -> [OpticsKitLens] {
        var result: [OpticsKitLens] = []
        var seenNames = Set<String>()

        if let checklist {
            for entry in checklist.entries where entry.category == .lens {
                let key = entry.name.lowercased()
                if seenNames.insert("checklist-\(key)").inserted {
                    result.append(OpticsKitLens(from: entry, source: .checklist))
                }
            }
        }
        for item in inventory where item.category == .lens {
            let key = item.name.lowercased()
            if seenNames.insert("locker-\(key)").inserted {
                result.append(OpticsKitLens(from: item))
            }
        }
        for entry in catalog where entry.category == .lens {
            let key = entry.name.lowercased()
            if seenNames.insert("db-\(key)").inserted {
                result.append(OpticsKitLens(from: entry))
            }
        }
        return result
    }
}

@MainActor
final class FieldCalculatorPreferences: ObservableObject {
    static let shared = FieldCalculatorPreferences()

    private enum Keys {
        static let unitSystem = "PhotoForge.fieldCalc.unitSystem"
        static let activeTab = "PhotoForge.fieldCalc.activeTab"
        static let selectedCameraID = "PhotoForge.fieldCalc.cameraID"
        static let selectedLensID = "PhotoForge.fieldCalc.lensID"
        static let focalLengthMM = "PhotoForge.fieldCalc.focalLengthMM"
        static let aperture = "PhotoForge.fieldCalc.aperture"
        static let teleconverter = "PhotoForge.fieldCalc.teleconverter"
        static let apscCropMode = "PhotoForge.fieldCalc.apscCropMode"
    }

    private let defaults: UserDefaults

    @Published var unitSystem: FieldUnitSystem {
        didSet { defaults.set(unitSystem.rawValue, forKey: Keys.unitSystem) }
    }

    @Published var activeTab: FieldCalculatorTab {
        didSet { defaults.set(activeTab.rawValue, forKey: Keys.activeTab) }
    }

    @Published var selectedCameraID: String? {
        didSet { defaults.set(selectedCameraID, forKey: Keys.selectedCameraID) }
    }

    @Published var selectedLensID: String? {
        didSet { defaults.set(selectedLensID, forKey: Keys.selectedLensID) }
    }

    @Published var focalLengthMM: Double {
        didSet { defaults.set(focalLengthMM, forKey: Keys.focalLengthMM) }
    }

    @Published var aperture: Double {
        didSet { defaults.set(aperture, forKey: Keys.aperture) }
    }

    @Published var teleconverter: TeleconverterOption {
        didSet { defaults.set(teleconverter.rawValue, forKey: Keys.teleconverter) }
    }

    @Published var apscCropMode: Bool {
        didSet { defaults.set(apscCropMode, forKey: Keys.apscCropMode) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.unitSystem = FieldUnitSystem(rawValue: defaults.string(forKey: Keys.unitSystem) ?? "") ?? .metric
        self.activeTab = FieldCalculatorTab(rawValue: defaults.string(forKey: Keys.activeTab) ?? "") ?? .panning
        self.selectedCameraID = defaults.string(forKey: Keys.selectedCameraID)
        self.selectedLensID = defaults.string(forKey: Keys.selectedLensID)

        let storedFocal = defaults.object(forKey: Keys.focalLengthMM) as? Double ?? 200.0
        self.focalLengthMM = min(1200.0, max(10.0, storedFocal))

        let storedAperture = defaults.object(forKey: Keys.aperture) as? Double ?? 2.8
        self.aperture = min(32.0, max(0.95, storedAperture))

        let storedTC = defaults.object(forKey: Keys.teleconverter) as? Double ?? 1.0
        self.teleconverter = TeleconverterOption.closest(to: storedTC)

        self.apscCropMode = defaults.bool(forKey: Keys.apscCropMode)
    }
}
