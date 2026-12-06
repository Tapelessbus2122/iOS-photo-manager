import CoreLocation
import Foundation

enum SolarLightPhase: String, CaseIterable, Hashable, Sendable {
    case night
    case astronomicalTwilight
    case nauticalTwilight
    case blueHour
    case goldenHour
    case daylight
    case harshMidday

    var title: String {
        switch self {
        case .night: return "Night"
        case .astronomicalTwilight: return "Astronomical Twilight"
        case .nauticalTwilight: return "Nautical Twilight"
        case .blueHour: return "Blue Hour"
        case .goldenHour: return "Golden Hour"
        case .daylight: return "Daylight"
        case .harshMidday: return "High Sun"
        }
    }

    var symbol: String {
        switch self {
        case .night: return "moon.stars.fill"
        case .astronomicalTwilight, .nauticalTwilight: return "sparkles"
        case .blueHour: return "moon.haze.fill"
        case .goldenHour: return "sun.horizon.fill"
        case .daylight: return "sun.max.fill"
        case .harshMidday: return "sun.max.trianglebadge.exclamationmark.fill"
        }
    }
}

struct SolarPosition: Hashable, Sendable {
    let date: Date
    let azimuthDegrees: Double
    let elevationDegrees: Double
    let shadowAzimuthDegrees: Double
    let shadowLengthFactor: Double?
    let phase: SolarLightPhase

    var cardinalAzimuth: String {
        SolarLunarCalculator.cardinalDirection(for: azimuthDegrees)
    }

    var isSunAboveHorizon: Bool {
        elevationDegrees > -0.833
    }
}

struct SolarQuickJumpEvent: Identifiable, Hashable, Sendable {
    let id: String
    let shortLabel: String
    let title: String
    let date: Date
    let symbol: String
}

struct DailySolarSchedule: Hashable, Sendable {
    let date: Date
    let timeZone: TimeZone
    let astronomicalDawn: Date?
    let nauticalDawn: Date?
    let civilDawn: Date?
    let sunrise: Date?
    let sunriseAzimuthDegrees: Double?
    let morningGoldenHourEnd: Date?
    let solarNoon: Date
    let solarNoonElevationDegrees: Double
    let afternoonGoldenHourStart: Date?
    let sunset: Date?
    let sunsetAzimuthDegrees: Double?
    let civilDusk: Date?
    let nauticalDusk: Date?
    let astronomicalDusk: Date?
    let daylightDurationSeconds: TimeInterval?

    var quickJumpEvents: [SolarQuickJumpEvent] {
        var events: [SolarQuickJumpEvent] = []
        if let civilDawn {
            events.append(SolarQuickJumpEvent(
                id: "blue-am",
                shortLabel: "Blue AM",
                title: "Morning Blue Hour Start",
                date: civilDawn,
                symbol: "moon.haze"
            ))
        }
        if let sunrise {
            events.append(SolarQuickJumpEvent(
                id: "sunrise",
                shortLabel: "Sunrise",
                title: "Sunrise",
                date: sunrise,
                symbol: "sunrise.fill"
            ))
        }
        if let morningGoldenHourEnd {
            events.append(SolarQuickJumpEvent(
                id: "golden-am-end",
                shortLabel: "Golden AM End",
                title: "Morning Golden Hour Ends",
                date: morningGoldenHourEnd,
                symbol: "sun.and.horizon"
            ))
        }
        events.append(SolarQuickJumpEvent(
            id: "solar-noon",
            shortLabel: "Noon",
            title: "Solar Noon",
            date: solarNoon,
            symbol: "sun.max.fill"
        ))
        if let afternoonGoldenHourStart {
            events.append(SolarQuickJumpEvent(
                id: "golden-pm",
                shortLabel: "Golden PM",
                title: "Evening Golden Hour Starts",
                date: afternoonGoldenHourStart,
                symbol: "sun.horizon.fill"
            ))
        }
        if let sunset {
            events.append(SolarQuickJumpEvent(
                id: "sunset",
                shortLabel: "Sunset",
                title: "Sunset",
                date: sunset,
                symbol: "sunset.fill"
            ))
        }
        if let civilDusk {
            events.append(SolarQuickJumpEvent(
                id: "blue-pm",
                shortLabel: "Blue PM",
                title: "Evening Blue Hour Ends",
                date: civilDusk,
                symbol: "moon.haze.fill"
            ))
        }
        return events
    }
}

struct LunarSnapshot: Hashable, Sendable {
    let date: Date
    let azimuthDegrees: Double
    let elevationDegrees: Double
    let illuminationFraction: Double
    let phaseFraction: Double
    let phaseName: String
    let phaseSymbol: String
    let moonrise: Date?
    let moonset: Date?

    var illuminationPercent: Int {
        Int((min(1, max(0, illuminationFraction)) * 100.0).rounded())
    }
}

enum LightingQuality: String, CaseIterable, Hashable, Sendable {
    case threeQuarterFrontlit
    case frontlit
    case sidelit
    case threeQuarterBacklit
    case overhead
    case backlit
    case flareRisk
    case blueHour
    case night

    var title: String {
        switch self {
        case .threeQuarterFrontlit: return "3/4 Frontlit"
        case .frontlit: return "Frontlit"
        case .sidelit: return "Side-Lit"
        case .threeQuarterBacklit: return "3/4 Backlit"
        case .overhead: return "High Overhead"
        case .backlit: return "Backlit"
        case .flareRisk: return "Direct Flare Risk"
        case .blueHour: return "Twilight / Blue Hour"
        case .night: return "Night / Artificial Light"
        }
    }

    var shortLabel: String {
        switch self {
        case .threeQuarterFrontlit: return "3/4 Front"
        case .frontlit: return "Frontlit"
        case .sidelit: return "Side-Lit"
        case .threeQuarterBacklit: return "3/4 Back"
        case .overhead: return "Overhead"
        case .backlit: return "Backlit"
        case .flareRisk: return "Flare Risk"
        case .blueHour: return "Twilight"
        case .night: return "Night"
        }
    }

    var guidance: String {
        switch self {
        case .threeQuarterFrontlit:
            return "Ideal directional light with crisp helmet/body modeling and rich livery saturation."
        case .frontlit:
            return "Sun behind camera gives clean exposure and vivid liveries with minimal cockpit shadow."
        case .sidelit:
            return "90° cross-light carves body lines; watch contrast across the shadow side of the car."
        case .threeQuarterBacklit:
            return "Rim-lit edges and glowing tire smoke/dust; bump exposure +0.3 to +0.7 EV for shadow detail."
        case .overhead:
            return "High noon sun creates short under-chassis shadows; polarizing filter helps tame windshield glare."
        case .backlit:
            return "Shooting toward strong backlight; expect dark wheel wells and glowing dust/heat haze."
        case .flareRisk:
            return "Low sun shines directly toward the lens cone — use a deep hood and watch AF contrast."
        case .blueHour:
            return "Balanced ambient glow for glowing brake rotors, headlights, and pan blurs."
        case .night:
            return "Sun well below horizon — rely on track floodlights, headlights, and fast f/2.8 or wider optics."
        }
    }

    var score: Int {
        switch self {
        case .threeQuarterFrontlit: return 98
        case .frontlit: return 90
        case .sidelit: return 82
        case .blueHour: return 76
        case .threeQuarterBacklit: return 70
        case .overhead: return 58
        case .backlit: return 45
        case .flareRisk: return 25
        case .night: return 20
        }
    }

    var symbol: String {
        switch self {
        case .threeQuarterFrontlit, .frontlit: return "sun.max.fill"
        case .sidelit: return "circle.lefthalf.filled"
        case .threeQuarterBacklit, .backlit: return "sun.horizon.fill"
        case .overhead: return "sun.min.fill"
        case .flareRisk: return "exclamationmark.triangle.fill"
        case .blueHour: return "moon.haze.fill"
        case .night: return "moon.stars.fill"
        }
    }
}

struct PinLightingAssessment: Hashable, Sendable {
    let sun: SolarPosition
    let aimBearingDegrees: Double?
    let angleDeltaDegrees: Double?
    let quality: LightingQuality
    let headline: String
    let detail: String
}

struct SessionLightingSummary: Hashable, Sendable {
    let bestQuality: LightingQuality
    let averageScore: Int
    let overlapsGoldenHour: Bool
    let overlapsTwilightOrNight: Bool
    let hasFlareRisk: Bool
    let minElevationDegrees: Double
    let maxElevationDegrees: Double
}

enum SolarLunarCalculator {
    private static let deg2rad = Double.pi / 180.0
    private static let rad2deg = 180.0 / Double.pi
    private static let earthRadiusMeters = 6_371_000.0
    private static let sunriseElevationThreshold = -0.833

    // MARK: - Geodesics & Time Zones

    static func normalizedDegrees(_ degrees: Double) -> Double {
        let mod = degrees.truncatingRemainder(dividingBy: 360.0)
        return mod < 0 ? mod + 360.0 : mod
    }

    static func shortestAngularDifference(_ a: Double, _ b: Double) -> Double {
        let diff = abs(normalizedDegrees(a) - normalizedDegrees(b))
        return min(diff, 360.0 - diff)
    }

    static func initialBearing(from start: CLLocationCoordinate2D, to end: CLLocationCoordinate2D) -> Double {
        let lat1 = start.latitude * deg2rad
        let lat2 = end.latitude * deg2rad
        let dLon = (end.longitude - start.longitude) * deg2rad
        let y = sin(dLon) * cos(lat2)
        let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLon)
        return normalizedDegrees(atan2(y, x) * rad2deg)
    }

    static func destinationCoordinate(
        from start: CLLocationCoordinate2D,
        bearingDegrees: Double,
        distanceMeters: Double
    ) -> CLLocationCoordinate2D {
        let lat1 = start.latitude * deg2rad
        let lon1 = start.longitude * deg2rad
        let brg = normalizedDegrees(bearingDegrees) * deg2rad
        let angularDistance = distanceMeters / earthRadiusMeters

        let sinLat2 = min(1.0, max(-1.0, sin(lat1) * cos(angularDistance) + cos(lat1) * sin(angularDistance) * cos(brg)))
        let lat2 = asin(sinLat2)
        let lon2 = lon1 + atan2(
            sin(brg) * sin(angularDistance) * cos(lat1),
            cos(angularDistance) - sin(lat1) * sin(lat2)
        )
        return CLLocationCoordinate2D(
            latitude: lat2 * rad2deg,
            longitude: normalizedLongitude(lon2 * rad2deg)
        )
    }

    static func cardinalDirection(for degrees: Double) -> String {
        let dirs = ["N", "NNE", "NE", "ENE", "E", "ESE", "SE", "SSE", "S", "SSW", "SW", "WSW", "W", "WNW", "NW", "NNW"]
        let idx = Int(((normalizedDegrees(degrees) + 11.25) / 22.5).rounded(.down)) % 16
        return dirs[max(0, min(15, idx))]
    }

    static func resolvedTimeZone(identifier: String?, longitude: Double) -> TimeZone {
        if let identifier = identifier?.trimmingCharacters(in: .whitespacesAndNewlines),
           !identifier.isEmpty,
           let tz = TimeZone(identifier: identifier) {
            return tz
        }
        let approxHours = max(-12, min(14, Int((longitude / 15.0).rounded())))
        return TimeZone(secondsFromGMT: approxHours * 3600) ?? .current
    }

    // MARK: - NOAA Solar Position

    static func solarPosition(at date: Date, coordinate: CLLocationCoordinate2D) -> SolarPosition {
        let jd = julianDay(for: date)
        let t = (jd - 2451545.0) / 36525.0

        let ecl = solarEclipticElements(t: t)
        let declRad = ecl.declinationRad
        let eotMinutes = ecl.equationOfTimeMinutes

        var utcCalendar = Calendar(identifier: .gregorian)
        utcCalendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let comps = utcCalendar.dateComponents([.hour, .minute, .second, .nanosecond], from: date)
        let utcMinutes = Double(comps.hour ?? 0) * 60.0
            + Double(comps.minute ?? 0)
            + Double(comps.second ?? 0) / 60.0
            + Double(comps.nanosecond ?? 0) / 60_000_000_000.0

        var trueSolarTime = (utcMinutes + eotMinutes + 4.0 * coordinate.longitude)
            .truncatingRemainder(dividingBy: 1440.0)
        if trueSolarTime < 0 { trueSolarTime += 1440.0 }

        var hourAngleDeg = trueSolarTime / 4.0 - 180.0
        if hourAngleDeg < -180.0 { hourAngleDeg += 360.0 }

        let latRad = clampLatitude(coordinate.latitude) * deg2rad
        let haRad = hourAngleDeg * deg2rad

        let cosZenith = min(1.0, max(-1.0, sin(latRad) * sin(declRad) + cos(latRad) * cos(declRad) * cos(haRad)))
        let zenithRad = acos(cosZenith)
        let zenithDeg = zenithRad * rad2deg
        let elevationDegrees = 90.0 - zenithDeg

        let azimuthDegrees: Double
        let denom = cos(latRad) * sin(zenithRad)
        if abs(denom) < 1e-9 {
            azimuthDegrees = hourAngleDeg >= 0 ? 270.0 : 90.0
        } else {
            let cosAz = min(1.0, max(-1.0, (sin(latRad) * cosZenith - sin(declRad)) / denom))
            let azOffset = acos(cosAz) * rad2deg
            if hourAngleDeg > 0 {
                azimuthDegrees = normalizedDegrees(azOffset + 180.0)
            } else {
                azimuthDegrees = normalizedDegrees(540.0 - azOffset)
            }
        }

        let shadowAzimuth = normalizedDegrees(azimuthDegrees + 180.0)
        let shadowFactor: Double? = elevationDegrees > 0.5
            ? min(50.0, 1.0 / tan(elevationDegrees * deg2rad))
            : nil

        let phase: SolarLightPhase
        switch elevationDegrees {
        case ..<(-18.0): phase = .night
        case ..<(-12.0): phase = .astronomicalTwilight
        case ..<(-6.0): phase = .nauticalTwilight
        case ..<sunriseElevationThreshold: phase = .blueHour
        case ..<6.0: phase = .goldenHour
        case ..<55.0: phase = .daylight
        default: phase = .harshMidday
        }

        return SolarPosition(
            date: date,
            azimuthDegrees: azimuthDegrees,
            elevationDegrees: elevationDegrees,
            shadowAzimuthDegrees: shadowAzimuth,
            shadowLengthFactor: shadowFactor,
            phase: phase
        )
    }

    static func dailySolarSchedule(
        for date: Date,
        coordinate: CLLocationCoordinate2D,
        timeZone: TimeZone
    ) -> DailySolarSchedule {
        let dayStart = startOfDay(for: date, in: timeZone)
        let stepSeconds: TimeInterval = 300 // 5 minutes
        let stepCount = 288

        var elevations = [Double]()
        elevations.reserveCapacity(stepCount + 1)
        var maxEl = -Double.infinity
        var maxIdx = stepCount / 2

        for i in 0...stepCount {
            let sampleDate = dayStart.addingTimeInterval(Double(i) * stepSeconds)
            let el = solarPosition(at: sampleDate, coordinate: coordinate).elevationDegrees
            elevations.append(el)
            if el > maxEl {
                maxEl = el
                maxIdx = i
            }
        }

        // Refine solar noon via ternary search around peak window
        let peakLow = dayStart.addingTimeInterval(Double(max(0, maxIdx - 1)) * stepSeconds)
        let peakHigh = dayStart.addingTimeInterval(Double(min(stepCount, maxIdx + 1)) * stepSeconds)
        var lo = peakLow.timeIntervalSince1970
        var hi = peakHigh.timeIntervalSince1970
        for _ in 0..<24 {
            let m1 = lo + (hi - lo) / 3.0
            let m2 = hi - (hi - lo) / 3.0
            let e1 = solarPosition(at: Date(timeIntervalSince1970: m1), coordinate: coordinate).elevationDegrees
            let e2 = solarPosition(at: Date(timeIntervalSince1970: m2), coordinate: coordinate).elevationDegrees
            if e1 < e2 { lo = m1 } else { hi = m2 }
        }
        let noonDate = Date(timeIntervalSince1970: (lo + hi) * 0.5)
        let noonElevation = solarPosition(at: noonDate, coordinate: coordinate).elevationDegrees

        func findCrossing(threshold: Double, rising: Bool) -> Date? {
            for i in 0..<stepCount {
                let a = elevations[i] - threshold
                let b = elevations[i + 1] - threshold
                let matches = rising ? (a < 0 && b >= 0) : (a >= 0 && b < 0)
                if matches {
                    var low = dayStart.addingTimeInterval(Double(i) * stepSeconds).timeIntervalSince1970
                    var high = dayStart.addingTimeInterval(Double(i + 1) * stepSeconds).timeIntervalSince1970
                    for _ in 0..<14 {
                        let mid = (low + high) * 0.5
                        let val = solarPosition(at: Date(timeIntervalSince1970: mid), coordinate: coordinate).elevationDegrees - threshold
                        if rising {
                            if val < 0 { low = mid } else { high = mid }
                        } else {
                            if val >= 0 { low = mid } else { high = mid }
                        }
                    }
                    return Date(timeIntervalSince1970: (low + high) * 0.5)
                }
            }
            return nil
        }

        let astroDawn = findCrossing(threshold: -18.0, rising: true)
        let nautDawn = findCrossing(threshold: -12.0, rising: true)
        let civilDawn = findCrossing(threshold: -6.0, rising: true)
        let sunrise = findCrossing(threshold: sunriseElevationThreshold, rising: true)
        let morningGoldenEnd = findCrossing(threshold: 6.0, rising: true)
        let afternoonGoldenStart = findCrossing(threshold: 6.0, rising: false)
        let sunset = findCrossing(threshold: sunriseElevationThreshold, rising: false)
        let civilDusk = findCrossing(threshold: -6.0, rising: false)
        let nautDusk = findCrossing(threshold: -12.0, rising: false)
        let astroDusk = findCrossing(threshold: -18.0, rising: false)

        let sunriseAz = sunrise.map { solarPosition(at: $0, coordinate: coordinate).azimuthDegrees }
        let sunsetAz = sunset.map { solarPosition(at: $0, coordinate: coordinate).azimuthDegrees }

        let daylightDuration: TimeInterval?
        if let sunrise, let sunset, sunset >= sunrise {
            daylightDuration = sunset.timeIntervalSince(sunrise)
        } else if noonElevation > sunriseElevationThreshold && sunrise == nil && sunset == nil {
            daylightDuration = 86_400
        } else {
            daylightDuration = nil
        }

        return DailySolarSchedule(
            date: dayStart,
            timeZone: timeZone,
            astronomicalDawn: astroDawn,
            nauticalDawn: nautDawn,
            civilDawn: civilDawn,
            sunrise: sunrise,
            sunriseAzimuthDegrees: sunriseAz,
            morningGoldenHourEnd: morningGoldenEnd,
            solarNoon: noonDate,
            solarNoonElevationDegrees: noonElevation,
            afternoonGoldenHourStart: afternoonGoldenStart,
            sunset: sunset,
            sunsetAzimuthDegrees: sunsetAz,
            civilDusk: civilDusk,
            nauticalDusk: nautDusk,
            astronomicalDusk: astroDusk,
            daylightDurationSeconds: daylightDuration
        )
    }

    // MARK: - Lunar Position & Phase

    static func lunarPosition(
        at date: Date,
        coordinate: CLLocationCoordinate2D
    ) -> (azimuth: Double, elevation: Double, illumination: Double, phaseFraction: Double) {
        let jd = julianDay(for: date)
        let d = jd - 2451545.0
        let t = d / 36525.0

        // Sun ecliptic longitude
        let sun = solarEclipticElements(t: t)

        // Moon orbital elements (low-precision Meeus / SunCalc geocentric coordinates)
        let lMean = normalizedDegrees(218.316 + 13.176396 * d)
        let mMean = normalizedDegrees(134.963 + 13.064993 * d)
        let fMean = normalizedDegrees(93.272 + 13.229350 * d)
        let dElong = normalizedDegrees(lMean - sun.trueLongitudeDeg)

        let mRad = mMean * deg2rad
        let fRad = fMean * deg2rad
        let dRad = dElong * deg2rad

        // Main periodic terms for Moon ecliptic longitude & latitude
        let lambdaMoonDeg = normalizedDegrees(
            lMean
                + 6.289 * sin(mRad)
                + 1.274 * sin(2.0 * dRad - mRad)
                + 0.658 * sin(2.0 * dRad)
                + 0.214 * sin(2.0 * mRad)
                - 0.186 * sin(sun.meanAnomalyDeg * deg2rad)
        )
        let betaMoonDeg = 5.128 * sin(fRad)
            + 0.280 * sin(mRad + fRad)
            + 0.277 * sin(fRad - mRad)
            + 0.173 * sin(2.0 * dRad - fRad)

        let lRad = lambdaMoonDeg * deg2rad
        let bRad = betaMoonDeg * deg2rad
        let eps = sun.obliquityRad

        let raMoonRad = atan2(
            sin(lRad) * cos(eps) - tan(bRad) * sin(eps),
            cos(lRad)
        )
        let sinDecMoon = min(1.0, max(-1.0, sin(bRad) * cos(eps) + cos(bRad) * sin(eps) * sin(lRad)))
        let decMoonRad = asin(sinDecMoon)

        // Greenwich Mean Sidereal Time in degrees
        let gmst = normalizedDegrees(280.46061837 + 360.98564736629 * d + 0.000387933 * t * t)
        let lstRad = normalizedDegrees(gmst + coordinate.longitude) * deg2rad
        let hourAngleRad = lstRad - raMoonRad

        let latRad = clampLatitude(coordinate.latitude) * deg2rad
        let sinAlt = min(1.0, max(-1.0, sin(latRad) * sin(decMoonRad) + cos(latRad) * cos(decMoonRad) * cos(hourAngleRad)))
        let rawAltitudeDeg = asin(sinAlt) * rad2deg
        // Parallax adjustment (~0.95° horizontal parallax)
        let parallaxDeg = 0.95 * cos(rawAltitudeDeg * deg2rad)
        let elevation = rawAltitudeDeg - parallaxDeg

        // Azimuth clockwise from North
        let yAz = -sin(hourAngleRad)
        let xAz = tan(decMoonRad) * cos(latRad) - sin(latRad) * cos(hourAngleRad)
        let azimuth = normalizedDegrees(atan2(yAz, xAz) * rad2deg)

        // Phase elongation between Moon & Sun
        let moonElongationDeg = normalizedDegrees(lambdaMoonDeg - sun.apparentLongitudeDeg)
        let phaseFraction = moonElongationDeg / 360.0
        let illumination = 0.5 * (1.0 - cos(moonElongationDeg * deg2rad))

        return (azimuth: azimuth, elevation: elevation, illumination: illumination, phaseFraction: phaseFraction)
    }

    static func lunarSnapshot(
        at date: Date,
        coordinate: CLLocationCoordinate2D,
        timeZone: TimeZone
    ) -> LunarSnapshot {
        let pos = lunarPosition(at: date, coordinate: coordinate)
        let (phaseName, phaseSymbol) = moonPhaseMetadata(for: pos.phaseFraction)

        let dayStart = startOfDay(for: date, in: timeZone)
        let stepSeconds: TimeInterval = 900 // 15 minutes
        let stepCount = 96
        let horizonThreshold = -0.25

        var samples = [Double]()
        samples.reserveCapacity(stepCount + 1)
        for i in 0...stepCount {
            let sampleDate = dayStart.addingTimeInterval(Double(i) * stepSeconds)
            samples.append(lunarPosition(at: sampleDate, coordinate: coordinate).elevation)
        }

        func findLunarCrossing(rising: Bool) -> Date? {
            for i in 0..<stepCount {
                let a = samples[i] - horizonThreshold
                let b = samples[i + 1] - horizonThreshold
                let matches = rising ? (a < 0 && b >= 0) : (a >= 0 && b < 0)
                if matches {
                    var low = dayStart.addingTimeInterval(Double(i) * stepSeconds).timeIntervalSince1970
                    var high = dayStart.addingTimeInterval(Double(i + 1) * stepSeconds).timeIntervalSince1970
                    for _ in 0..<12 {
                        let mid = (low + high) * 0.5
                        let val = lunarPosition(at: Date(timeIntervalSince1970: mid), coordinate: coordinate).elevation - horizonThreshold
                        if rising {
                            if val < 0 { low = mid } else { high = mid }
                        } else {
                            if val >= 0 { low = mid } else { high = mid }
                        }
                    }
                    return Date(timeIntervalSince1970: (low + high) * 0.5)
                }
            }
            return nil
        }

        return LunarSnapshot(
            date: date,
            azimuthDegrees: pos.azimuth,
            elevationDegrees: pos.elevation,
            illuminationFraction: pos.illumination,
            phaseFraction: pos.phaseFraction,
            phaseName: phaseName,
            phaseSymbol: phaseSymbol,
            moonrise: findLunarCrossing(rising: true),
            moonset: findLunarCrossing(rising: false)
        )
    }

    // MARK: - Aim & Lighting Assessment

    static func assessLighting(sun: SolarPosition, aimBearingDegrees: Double?) -> PinLightingAssessment {
        if sun.elevationDegrees < -6.0 {
            let headline = sun.phase == .astronomicalTwilight || sun.phase == .nauticalTwilight
                ? "Twilight — headlights & glow"
                : "Night — artificial track lighting"
            return PinLightingAssessment(
                sun: sun,
                aimBearingDegrees: aimBearingDegrees,
                angleDeltaDegrees: nil,
                quality: .night,
                headline: headline,
                detail: LightingQuality.night.guidance
            )
        }

        if sun.elevationDegrees < sunriseElevationThreshold {
            return PinLightingAssessment(
                sun: sun,
                aimBearingDegrees: aimBearingDegrees,
                angleDeltaDegrees: aimBearingDegrees.map { shortestAngularDifference($0, sun.azimuthDegrees) },
                quality: .blueHour,
                headline: "Blue Hour ambient light",
                detail: LightingQuality.blueHour.guidance
            )
        }

        guard let aimBearingDegrees else {
            if sun.elevationDegrees >= 58.0 {
                return PinLightingAssessment(
                    sun: sun,
                    aimBearingDegrees: nil,
                    angleDeltaDegrees: nil,
                    quality: .overhead,
                    headline: "High Sun (\(Int(sun.elevationDegrees.rounded()))°)",
                    detail: LightingQuality.overhead.guidance
                )
            }
            let genericQuality: LightingQuality = sun.elevationDegrees < 6.0 ? .threeQuarterFrontlit : .sidelit
            return PinLightingAssessment(
                sun: sun,
                aimBearingDegrees: nil,
                angleDeltaDegrees: nil,
                quality: genericQuality,
                headline: "\(sun.phase.title) · Sun \(sun.cardinalAzimuth) (\(Int(sun.azimuthDegrees.rounded()))°)",
                detail: "Set camera aim on this pin for Frontlit / Sidelit / Backlit flare checks."
            )
        }

        let delta = shortestAngularDifference(aimBearingDegrees, sun.azimuthDegrees)
        let quality: LightingQuality
        if delta <= 25.0 && sun.elevationDegrees < 22.0 {
            quality = .flareRisk
        } else if sun.elevationDegrees >= 58.0 {
            quality = .overhead
        } else if delta >= 150.0 {
            quality = .frontlit
        } else if delta >= 115.0 {
            quality = .threeQuarterFrontlit
        } else if delta >= 65.0 {
            quality = .sidelit
        } else if delta >= 25.0 {
            quality = .threeQuarterBacklit
        } else {
            quality = .backlit
        }

        let aimCard = cardinalDirection(for: aimBearingDegrees)
        let sunCard = cardinalDirection(for: sun.azimuthDegrees)
        return PinLightingAssessment(
            sun: sun,
            aimBearingDegrees: aimBearingDegrees,
            angleDeltaDegrees: delta,
            quality: quality,
            headline: "\(quality.title) · Aim \(aimCard) / Sun \(sunCard)",
            detail: quality.guidance
        )
    }

    static func assessSessionWindow(
        start: Date,
        end: Date,
        coordinate: CLLocationCoordinate2D,
        aimBearingDegrees: Double?
    ) -> SessionLightingSummary {
        let clampedEnd = max(start, end)
        let duration = clampedEnd.timeIntervalSince(start)
        let samples: [Date]
        if duration <= 0 {
            samples = [start]
        } else {
            let segments = max(2, min(96, Int(ceil(duration / 900.0))))
            let step = duration / Double(segments)
            samples = (0...segments).map { index in
                index == segments ? clampedEnd : start.addingTimeInterval(Double(index) * step)
            }
        }

        var assessments: [PinLightingAssessment] = []
        var overlapsGolden = false
        var overlapsTwilightOrNight = false
        var hasFlareRisk = false
        var minEl = Double.infinity
        var maxEl = -Double.infinity

        for sample in samples {
            let sun = solarPosition(at: sample, coordinate: coordinate)
            minEl = min(minEl, sun.elevationDegrees)
            maxEl = max(maxEl, sun.elevationDegrees)
            if sun.phase == .goldenHour { overlapsGolden = true }
            if sun.elevationDegrees < 6.0 && sun.elevationDegrees >= sunriseElevationThreshold { overlapsGolden = true }
            if sun.elevationDegrees < sunriseElevationThreshold { overlapsTwilightOrNight = true }
            let assessment = assessLighting(sun: sun, aimBearingDegrees: aimBearingDegrees)
            if assessment.quality == .flareRisk { hasFlareRisk = true }
            assessments.append(assessment)
        }

        let best = assessments.max(by: { $0.quality.score < $1.quality.score })?.quality ?? .sidelit
        let avgScore = Int((Double(assessments.map(\.quality.score).reduce(0, +)) / Double(max(1, assessments.count))).rounded())

        return SessionLightingSummary(
            bestQuality: best,
            averageScore: avgScore,
            overlapsGoldenHour: overlapsGolden,
            overlapsTwilightOrNight: overlapsTwilightOrNight,
            hasFlareRisk: hasFlareRisk,
            minElevationDegrees: minEl,
            maxElevationDegrees: maxEl
        )
    }

    // MARK: - Helpers

    static func startOfDay(for date: Date, in timeZone: TimeZone) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.startOfDay(for: date)
    }

    static func date(on day: Date, minutesFromMidnight: Int, in timeZone: TimeZone) -> Date {
        let start = startOfDay(for: day, in: timeZone)
        let clamped = max(0, min(1439, minutesFromMidnight))
        return start.addingTimeInterval(Double(clamped) * 60.0)
    }

    static func minutesFromMidnight(for date: Date, in timeZone: TimeZone) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let comps = calendar.dateComponents([.hour, .minute], from: date)
        return max(0, min(1439, (comps.hour ?? 0) * 60 + (comps.minute ?? 0)))
    }

    private static func julianDay(for date: Date) -> Double {
        date.timeIntervalSince1970 / 86400.0 + 2440587.5
    }

    private struct SolarEclipticElements {
        let meanLongitudeDeg: Double
        let meanAnomalyDeg: Double
        let trueLongitudeDeg: Double
        let apparentLongitudeDeg: Double
        let obliquityRad: Double
        let declinationRad: Double
        let equationOfTimeMinutes: Double
    }

    private static func solarEclipticElements(t: Double) -> SolarEclipticElements {
        let geomMeanLongSun = normalizedDegrees(280.46646 + t * (36000.76983 + 0.0003032 * t))
        let geomMeanAnomSun = normalizedDegrees(357.52911 + t * (35999.05029 - 0.0001537 * t))
        let eccent = 0.016708634 - t * (0.000042037 + 0.0000001267 * t)
        let mRad = geomMeanAnomSun * deg2rad
        let sunEqOfCtr = sin(mRad) * (1.914602 - t * (0.004817 + 0.000014 * t))
            + sin(2.0 * mRad) * (0.019993 - 0.000101 * t)
            + sin(3.0 * mRad) * 0.000289
        let sunTrueLong = normalizedDegrees(geomMeanLongSun + sunEqOfCtr)
        let omega = 125.04 - 1934.136 * t
        let sunAppLong = normalizedDegrees(sunTrueLong - 0.00569 - 0.00478 * sin(omega * deg2rad))

        let meanObliqEcliptic = 23.0 + (26.0 + (21.448 - t * (46.8150 + t * (0.00059 - t * 0.001813))) / 60.0) / 60.0
        let obliqCorr = meanObliqEcliptic + 0.00256 * cos(omega * deg2rad)
        let obliqRad = obliqCorr * deg2rad

        let sinDecl = min(1.0, max(-1.0, sin(obliqRad) * sin(sunAppLong * deg2rad)))
        let declRad = asin(sinDecl)

        let varY = pow(tan((obliqCorr / 2.0) * deg2rad), 2)
        let l0Rad = geomMeanLongSun * deg2rad
        let eotMinutes = 4.0 * rad2deg * (
            varY * sin(2.0 * l0Rad)
                - 2.0 * eccent * sin(mRad)
                + 4.0 * eccent * varY * sin(mRad) * cos(2.0 * l0Rad)
                - 0.5 * varY * varY * sin(4.0 * l0Rad)
                - 1.25 * eccent * eccent * sin(2.0 * mRad)
        )

        return SolarEclipticElements(
            meanLongitudeDeg: geomMeanLongSun,
            meanAnomalyDeg: geomMeanAnomSun,
            trueLongitudeDeg: sunTrueLong,
            apparentLongitudeDeg: sunAppLong,
            obliquityRad: obliqRad,
            declinationRad: declRad,
            equationOfTimeMinutes: eotMinutes
        )
    }

    private static func moonPhaseMetadata(for phaseFraction: Double) -> (name: String, symbol: String) {
        let p = phaseFraction - floor(phaseFraction)
        switch p {
        case ..<0.03, 0.97...:
            return ("New Moon", "moonphase.new.moon")
        case ..<0.22:
            return ("Waxing Crescent", "moonphase.waxing.crescent")
        case ..<0.28:
            return ("First Quarter", "moonphase.first.quarter")
        case ..<0.47:
            return ("Waxing Gibbous", "moonphase.waxing.gibbous")
        case ..<0.53:
            return ("Full Moon", "moonphase.full.moon")
        case ..<0.72:
            return ("Waning Gibbous", "moonphase.waning.gibbous")
        case ..<0.78:
            return ("Last Quarter", "moonphase.last.quarter")
        default:
            return ("Waning Crescent", "moonphase.waning.crescent")
        }
    }

    private static func clampLatitude(_ lat: Double) -> Double {
        min(89.99, max(-89.99, lat))
    }

    private static func normalizedLongitude(_ lon: Double) -> Double {
        var wrapped = (lon + 180.0).truncatingRemainder(dividingBy: 360.0)
        if wrapped < 0 { wrapped += 360.0 }
        return wrapped - 180.0
    }
}
