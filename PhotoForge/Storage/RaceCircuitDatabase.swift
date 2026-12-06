import CoreLocation
import Foundation

enum RaceCircuitRegion: String, CaseIterable, Identifiable, Hashable, Sendable {
    case northAmerica = "North America"
    case europe = "Europe"
    case asiaPacific = "Asia-Pacific"
    case southAmericaAndMiddleEast = "South America & Middle East"

    var id: String { rawValue }
}

struct RaceCircuitPreset: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let shortName: String
    let country: String
    let region: RaceCircuitRegion
    let latitude: Double
    let longitude: Double
    let timeZoneIdentifier: String
    let searchAliases: [String]

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    var timeZone: TimeZone {
        TimeZone(identifier: timeZoneIdentifier)
            ?? SolarLunarCalculator.resolvedTimeZone(identifier: timeZoneIdentifier, longitude: longitude)
    }

    var locationSelection: ShootLocationSelection {
        ShootLocationSelection(
            id: "circuit.\(id)",
            name: shortName,
            subtitle: "\(name) · \(country)",
            latitude: latitude,
            longitude: longitude,
            timeZoneIdentifier: timeZoneIdentifier
        )
    }
}

enum RaceCircuitDatabase {
    static let allCircuits: [RaceCircuitPreset] = [
        // MARK: North America (15)
        RaceCircuitPreset(
            id: "laguna-seca",
            name: "WeatherTech Raceway Laguna Seca",
            shortName: "Laguna Seca",
            country: "USA",
            region: .northAmerica,
            latitude: 36.5844,
            longitude: -121.7533,
            timeZoneIdentifier: "America/Los_Angeles",
            searchAliases: ["laguna seca", "monterey", "corkscrew", "weathertech raceway"]
        ),
        RaceCircuitPreset(
            id: "sonoma",
            name: "Sonoma Raceway",
            shortName: "Sonoma",
            country: "USA",
            region: .northAmerica,
            latitude: 38.1615,
            longitude: -122.4547,
            timeZoneIdentifier: "America/Los_Angeles",
            searchAliases: ["sonoma", "sears point", "infineon"]
        ),
        RaceCircuitPreset(
            id: "cota",
            name: "Circuit of The Americas",
            shortName: "COTA",
            country: "USA",
            region: .northAmerica,
            latitude: 30.1328,
            longitude: -97.6411,
            timeZoneIdentifier: "America/Chicago",
            searchAliases: ["cota", "austin", "circuit of the americas"]
        ),
        RaceCircuitPreset(
            id: "daytona",
            name: "Daytona International Speedway",
            shortName: "Daytona",
            country: "USA",
            region: .northAmerica,
            latitude: 29.1852,
            longitude: -81.0705,
            timeZoneIdentifier: "America/New_York",
            searchAliases: ["daytona", "rolex 24", "daytona 500"]
        ),
        RaceCircuitPreset(
            id: "sebring",
            name: "Sebring International Raceway",
            shortName: "Sebring",
            country: "USA",
            region: .northAmerica,
            latitude: 27.4547,
            longitude: -81.3483,
            timeZoneIdentifier: "America/New_York",
            searchAliases: ["sebring", "12 hours of sebring"]
        ),
        RaceCircuitPreset(
            id: "road-atlanta",
            name: "Michelin Raceway Road Atlanta",
            shortName: "Road Atlanta",
            country: "USA",
            region: .northAmerica,
            latitude: 34.1456,
            longitude: -83.8177,
            timeZoneIdentifier: "America/New_York",
            searchAliases: ["road atlanta", "petit le mans", "braselton"]
        ),
        RaceCircuitPreset(
            id: "watkins-glen",
            name: "Watkins Glen International",
            shortName: "Watkins Glen",
            country: "USA",
            region: .northAmerica,
            latitude: 42.3369,
            longitude: -76.9272,
            timeZoneIdentifier: "America/New_York",
            searchAliases: ["watkins glen", "the glen"]
        ),
        RaceCircuitPreset(
            id: "road-america",
            name: "Road America",
            shortName: "Road America",
            country: "USA",
            region: .northAmerica,
            latitude: 43.7978,
            longitude: -87.9896,
            timeZoneIdentifier: "America/Chicago",
            searchAliases: ["road america", "elkhart lake"]
        ),
        RaceCircuitPreset(
            id: "indianapolis",
            name: "Indianapolis Motor Speedway",
            shortName: "Indianapolis",
            country: "USA",
            region: .northAmerica,
            latitude: 39.7950,
            longitude: -86.2347,
            timeZoneIdentifier: "America/Indiana/Indianapolis",
            searchAliases: ["indianapolis", "indy", "brickyard", "ims"]
        ),
        RaceCircuitPreset(
            id: "vir",
            name: "Virginia International Raceway",
            shortName: "VIR",
            country: "USA",
            region: .northAmerica,
            latitude: 36.5668,
            longitude: -79.2055,
            timeZoneIdentifier: "America/New_York",
            searchAliases: ["vir", "virginia international", "alton"]
        ),
        RaceCircuitPreset(
            id: "mid-ohio",
            name: "Mid-Ohio Sports Car Course",
            shortName: "Mid-Ohio",
            country: "USA",
            region: .northAmerica,
            latitude: 40.6894,
            longitude: -82.6366,
            timeZoneIdentifier: "America/New_York",
            searchAliases: ["mid-ohio", "mid ohio", "lexington ohio"]
        ),
        RaceCircuitPreset(
            id: "barber",
            name: "Barber Motorsports Park",
            shortName: "Barber",
            country: "USA",
            region: .northAmerica,
            latitude: 33.5327,
            longitude: -86.6197,
            timeZoneIdentifier: "America/Chicago",
            searchAliases: ["barber", "birmingham"]
        ),
        RaceCircuitPreset(
            id: "long-beach",
            name: "Long Beach Street Circuit",
            shortName: "Long Beach",
            country: "USA",
            region: .northAmerica,
            latitude: 33.7654,
            longitude: -118.1893,
            timeZoneIdentifier: "America/Los_Angeles",
            searchAliases: ["long beach", "acura grand prix"]
        ),
        RaceCircuitPreset(
            id: "mosport",
            name: "Canadian Tire Motorsport Park",
            shortName: "Mosport (CTMP)",
            country: "Canada",
            region: .northAmerica,
            latitude: 44.0481,
            longitude: -78.6756,
            timeZoneIdentifier: "America/Toronto",
            searchAliases: ["mosport", "ctmp", "canadian tire", "bowmanville"]
        ),
        RaceCircuitPreset(
            id: "montreal",
            name: "Circuit Gilles-Villeneuve",
            shortName: "Montreal (CGV)",
            country: "Canada",
            region: .northAmerica,
            latitude: 45.5006,
            longitude: -73.5225,
            timeZoneIdentifier: "America/Toronto",
            searchAliases: ["gilles-villeneuve", "gilles villeneuve", "montreal", "ile notre dame"]
        ),

        // MARK: Europe (16)
        RaceCircuitPreset(
            id: "spa",
            name: "Circuit de Spa-Francorchamps",
            shortName: "Spa-Francorchamps",
            country: "Belgium",
            region: .europe,
            latitude: 50.4372,
            longitude: 5.9714,
            timeZoneIdentifier: "Europe/Brussels",
            searchAliases: ["spa", "francorchamps", "eau rouge", "stavelot"]
        ),
        RaceCircuitPreset(
            id: "le-mans",
            name: "Circuit de la Sarthe (Le Mans)",
            shortName: "Le Mans",
            country: "France",
            region: .europe,
            latitude: 47.9560,
            longitude: 0.2078,
            timeZoneIdentifier: "Europe/Paris",
            searchAliases: ["le mans", "sarthe", "24h le mans"]
        ),
        RaceCircuitPreset(
            id: "nurburgring",
            name: "Nürburgring GP & Nordschleife",
            shortName: "Nürburgring",
            country: "Germany",
            region: .europe,
            latitude: 50.3356,
            longitude: 6.9475,
            timeZoneIdentifier: "Europe/Berlin",
            searchAliases: ["nurburgring", "nürburgring", "nordschleife", "green hell"]
        ),
        RaceCircuitPreset(
            id: "silverstone",
            name: "Silverstone Circuit",
            shortName: "Silverstone",
            country: "United Kingdom",
            region: .europe,
            latitude: 52.0786,
            longitude: -1.0169,
            timeZoneIdentifier: "Europe/London",
            searchAliases: ["silverstone", "british gp"]
        ),
        RaceCircuitPreset(
            id: "brands-hatch",
            name: "Brands Hatch",
            shortName: "Brands Hatch",
            country: "United Kingdom",
            region: .europe,
            latitude: 51.3569,
            longitude: 0.2631,
            timeZoneIdentifier: "Europe/London",
            searchAliases: ["brands hatch", "kent"]
        ),
        RaceCircuitPreset(
            id: "monza",
            name: "Autodromo Nazionale Monza",
            shortName: "Monza",
            country: "Italy",
            region: .europe,
            latitude: 45.6156,
            longitude: 9.2811,
            timeZoneIdentifier: "Europe/Rome",
            searchAliases: ["monza", "parabolica", "temple of speed"]
        ),
        RaceCircuitPreset(
            id: "imola",
            name: "Autodromo Enzo e Dino Ferrari (Imola)",
            shortName: "Imola",
            country: "Italy",
            region: .europe,
            latitude: 44.3439,
            longitude: 11.7167,
            timeZoneIdentifier: "Europe/Rome",
            searchAliases: ["imola", "enzo e dino ferrari", "emilia romagna"]
        ),
        RaceCircuitPreset(
            id: "mugello",
            name: "Autodromo Internazionale del Mugello",
            shortName: "Mugello",
            country: "Italy",
            region: .europe,
            latitude: 43.9975,
            longitude: 11.3719,
            timeZoneIdentifier: "Europe/Rome",
            searchAliases: ["mugello", "scarperia"]
        ),
        RaceCircuitPreset(
            id: "monaco",
            name: "Circuit de Monaco",
            shortName: "Monaco",
            country: "Monaco",
            region: .europe,
            latitude: 43.7347,
            longitude: 7.4206,
            timeZoneIdentifier: "Europe/Monaco",
            searchAliases: ["monaco", "monte carlo"]
        ),
        RaceCircuitPreset(
            id: "barcelona",
            name: "Circuit de Barcelona-Catalunya",
            shortName: "Barcelona-Catalunya",
            country: "Spain",
            region: .europe,
            latitude: 41.5700,
            longitude: 2.2611,
            timeZoneIdentifier: "Europe/Madrid",
            searchAliases: ["barcelona", "catalunya", "montmelo"]
        ),
        RaceCircuitPreset(
            id: "paul-ricard",
            name: "Circuit Paul Ricard",
            shortName: "Paul Ricard",
            country: "France",
            region: .europe,
            latitude: 43.2506,
            longitude: 5.7917,
            timeZoneIdentifier: "Europe/Paris",
            searchAliases: ["paul ricard", "le castellet"]
        ),
        RaceCircuitPreset(
            id: "red-bull-ring",
            name: "Red Bull Ring",
            shortName: "Red Bull Ring",
            country: "Austria",
            region: .europe,
            latitude: 47.2197,
            longitude: 14.7647,
            timeZoneIdentifier: "Europe/Vienna",
            searchAliases: ["red bull ring", "spielberg", "a1-ring"]
        ),
        RaceCircuitPreset(
            id: "zandvoort",
            name: "Circuit Zandvoort",
            shortName: "Zandvoort",
            country: "Netherlands",
            region: .europe,
            latitude: 52.3888,
            longitude: 4.5409,
            timeZoneIdentifier: "Europe/Amsterdam",
            searchAliases: ["zandvoort", "dutch gp"]
        ),
        RaceCircuitPreset(
            id: "hungaroring",
            name: "Hungaroring",
            shortName: "Hungaroring",
            country: "Hungary",
            region: .europe,
            latitude: 47.5789,
            longitude: 19.2486,
            timeZoneIdentifier: "Europe/Budapest",
            searchAliases: ["hungaroring", "budapest", "mogyorod"]
        ),
        RaceCircuitPreset(
            id: "portimao",
            name: "Autódromo Internacional do Algarve",
            shortName: "Portimão",
            country: "Portugal",
            region: .europe,
            latitude: 37.2270,
            longitude: -8.6267,
            timeZoneIdentifier: "Europe/Lisbon",
            searchAliases: ["portimao", "portimão", "algarve"]
        ),
        RaceCircuitPreset(
            id: "hockenheim",
            name: "Hockenheimring",
            shortName: "Hockenheim",
            country: "Germany",
            region: .europe,
            latitude: 49.3278,
            longitude: 8.5658,
            timeZoneIdentifier: "Europe/Berlin",
            searchAliases: ["hockenheim", "hockenheimring"]
        ),

        // MARK: Asia-Pacific (7)
        RaceCircuitPreset(
            id: "suzuka",
            name: "Suzuka International Racing Course",
            shortName: "Suzuka",
            country: "Japan",
            region: .asiaPacific,
            latitude: 34.8431,
            longitude: 136.5410,
            timeZoneIdentifier: "Asia/Tokyo",
            searchAliases: ["suzuka", "130r", "japanese gp"]
        ),
        RaceCircuitPreset(
            id: "fuji",
            name: "Fuji Speedway",
            shortName: "Fuji Speedway",
            country: "Japan",
            region: .asiaPacific,
            latitude: 35.3717,
            longitude: 138.9267,
            timeZoneIdentifier: "Asia/Tokyo",
            searchAliases: ["fuji", "fuji speedway", "oyama"]
        ),
        RaceCircuitPreset(
            id: "motegi",
            name: "Mobility Resort Motegi",
            shortName: "Motegi",
            country: "Japan",
            region: .asiaPacific,
            latitude: 36.5333,
            longitude: 140.2267,
            timeZoneIdentifier: "Asia/Tokyo",
            searchAliases: ["motegi", "twin ring"]
        ),
        RaceCircuitPreset(
            id: "bathurst",
            name: "Mount Panorama Circuit (Bathurst)",
            shortName: "Bathurst",
            country: "Australia",
            region: .asiaPacific,
            latitude: -33.4497,
            longitude: 149.5553,
            timeZoneIdentifier: "Australia/Sydney",
            searchAliases: ["bathurst", "mount panorama", "12 hour"]
        ),
        RaceCircuitPreset(
            id: "albert-park",
            name: "Albert Park Grand Prix Circuit",
            shortName: "Melbourne (Albert Park)",
            country: "Australia",
            region: .asiaPacific,
            latitude: -37.8497,
            longitude: 144.9680,
            timeZoneIdentifier: "Australia/Melbourne",
            searchAliases: ["albert park", "melbourne", "australian gp"]
        ),
        RaceCircuitPreset(
            id: "marina-bay",
            name: "Marina Bay Street Circuit",
            shortName: "Singapore (Marina Bay)",
            country: "Singapore",
            region: .asiaPacific,
            latitude: 1.2914,
            longitude: 103.8640,
            timeZoneIdentifier: "Asia/Singapore",
            searchAliases: ["marina bay", "singapore"]
        ),
        RaceCircuitPreset(
            id: "sepang",
            name: "Sepang International Circuit",
            shortName: "Sepang",
            country: "Malaysia",
            region: .asiaPacific,
            latitude: 2.7608,
            longitude: 101.7383,
            timeZoneIdentifier: "Asia/Kuala_Lumpur",
            searchAliases: ["sepang", "kuala lumpur"]
        ),

        // MARK: South America & Middle East (4)
        RaceCircuitPreset(
            id: "interlagos",
            name: "Autódromo José Carlos Pace (Interlagos)",
            shortName: "Interlagos",
            country: "Brazil",
            region: .southAmericaAndMiddleEast,
            latitude: -23.7036,
            longitude: -46.6997,
            timeZoneIdentifier: "America/Sao_Paulo",
            searchAliases: ["interlagos", "sao paulo", "carlos pace"]
        ),
        RaceCircuitPreset(
            id: "bahrain",
            name: "Bahrain International Circuit",
            shortName: "Bahrain (Sakhir)",
            country: "Bahrain",
            region: .southAmericaAndMiddleEast,
            latitude: 26.0325,
            longitude: 50.5106,
            timeZoneIdentifier: "Asia/Bahrain",
            searchAliases: ["bahrain", "sakhir"]
        ),
        RaceCircuitPreset(
            id: "yas-marina",
            name: "Yas Marina Circuit",
            shortName: "Yas Marina (Abu Dhabi)",
            country: "UAE",
            region: .southAmericaAndMiddleEast,
            latitude: 24.4672,
            longitude: 54.6031,
            timeZoneIdentifier: "Asia/Dubai",
            searchAliases: ["yas marina", "abu dhabi"]
        ),
        RaceCircuitPreset(
            id: "jeddah",
            name: "Jeddah Corniche Circuit",
            shortName: "Jeddah Corniche",
            country: "Saudi Arabia",
            region: .southAmericaAndMiddleEast,
            latitude: 21.6319,
            longitude: 39.1044,
            timeZoneIdentifier: "Asia/Riyadh",
            searchAliases: ["jeddah", "corniche"]
        ),
    ]

    static func match(trackName: String) -> RaceCircuitPreset? {
        let query = trackName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return nil }
        return allCircuits.first { preset in
            if preset.shortName.lowercased() == query || preset.name.lowercased() == query {
                return true
            }
            if query.contains(preset.shortName.lowercased()) || preset.name.lowercased().contains(query) {
                return true
            }
            return preset.searchAliases.contains { alias in
                query.contains(alias) || alias.contains(query)
            }
        }
    }
}
