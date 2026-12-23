import SwiftUI

private struct SelectedCatalogID: Identifiable {
    let id: UUID
}

private enum DatabaseSeriesFilter: Identifiable {
    case all

    // Camera sub-filters
    case fullFrame
    case apsc
    case cinemaVlog
    case actionCameras
    case cameras360

    // Lens sub-filters
    case sonyLenses
    case tamronLenses
    case sigmaLenses
    case viltroxLenses
    case samyangLenses
    case laowaLenses
    case gMaster
    case gSeries
    case feStandard
    case zeiss
    case apscMount

    // Memory card sub-filters
    case sonyCards
    case lexarCards
    case sandiskCards
    case progradeCards
    case angelbirdCards
    case samsungCards
    case kingstonCards
    case cfexpressA
    case cfexpressB
    case sdUHSII
    case sdUHSI
    case microSD
    case nextorageCards
    case delkinCards
    case owcCards

    // Power sub-filters
    case powerBanks
    case cameraBatteries
    case chargers
    case ganChargers
    case vMountPower
    case powerStations
    case ankerPower
    case ugreenPower
    case nitecorePower
    case shargePower
    case xiaomiPower
    case smallRigPower
    case tiltaPower
    case applePower
    case djiPower
    case sonyPower

    // Drive & Reader sub-filters
    case portableSSDs
    case cardReaders
    case samsungStorage
    case sandiskStorage
    case lexarStorage
    case crucialStorage
    case owcStorage
    case progradeReaders
    case angelbirdReaders
    case pgytechReaders
    case sonyReaders

    // Tablet sub-filters
    case ipadPro
    case ipadAir
    case ipadStandard
    case ipadMini

    // Lighting sub-filters
    case speedlights
    case locationStrobes
    case flashTriggers
    case portableLEDs
    case lightModifiers
    case lightStands
    case sonyLighting
    case godoxLighting

    // Weather & Protection sub-filters
    case rainCovers
    case lensCoat
    case cameraBackpacks
    case rollersHardCases
    case peakDesignWeather
    case thinkTankWeather
    case pelicanCases

    // Accessories sub-filters
    case smallRigAccessories
    case cameraCages
    case actionCages
    case lensFilters
    case teleconverters
    case fieldMonitors
    case wirelessVideo
    case strapsClips
    case cablesAndTether
    case tracksideUtility
    case riggingTools
    case cleaningCare

    // Support sub-filters
    case tripods
    case monopods
    case gimbals
    case supportHeads

    // Audio sub-filters
    case wirelessMics
    case shotgunMics
    case fieldRecorders
    case lavalierMics
    case timecodeSync
    case headphones
    case sonyMIMics

    var id: String {
        switch self {
        case .all: return "all"
        case .fullFrame: return "fullFrame"
        case .apsc: return "apsc"
        case .cinemaVlog: return "cinemaVlog"
        case .actionCameras: return "actionCameras"
        case .cameras360: return "cameras360"
        case .sonyLenses: return "sonyLenses"
        case .tamronLenses: return "tamronLenses"
        case .sigmaLenses: return "sigmaLenses"
        case .viltroxLenses: return "viltroxLenses"
        case .samyangLenses: return "samyangLenses"
        case .laowaLenses: return "laowaLenses"
        case .gMaster: return "gMaster"
        case .gSeries: return "gSeries"
        case .feStandard: return "feStandard"
        case .zeiss: return "zeiss"
        case .apscMount: return "apscMount"
        case .sonyCards: return "sonyCards"
        case .lexarCards: return "lexarCards"
        case .sandiskCards: return "sandiskCards"
        case .progradeCards: return "progradeCards"
        case .angelbirdCards: return "angelbirdCards"
        case .samsungCards: return "samsungCards"
        case .kingstonCards: return "kingstonCards"
        case .cfexpressA: return "cfexpressA"
        case .cfexpressB: return "cfexpressB"
        case .sdUHSII: return "sdUHSII"
        case .sdUHSI: return "sdUHSI"
        case .microSD: return "microSD"
        case .nextorageCards: return "nextorageCards"
        case .delkinCards: return "delkinCards"
        case .owcCards: return "owcCards"
        case .powerBanks: return "powerBanks"
        case .cameraBatteries: return "cameraBatteries"
        case .chargers: return "chargers"
        case .ganChargers: return "ganChargers"
        case .vMountPower: return "vMountPower"
        case .powerStations: return "powerStations"
        case .ankerPower: return "ankerPower"
        case .ugreenPower: return "ugreenPower"
        case .nitecorePower: return "nitecorePower"
        case .shargePower: return "shargePower"
        case .xiaomiPower: return "xiaomiPower"
        case .smallRigPower: return "smallRigPower"
        case .tiltaPower: return "tiltaPower"
        case .applePower: return "applePower"
        case .djiPower: return "djiPower"
        case .sonyPower: return "sonyPower"
        case .portableSSDs: return "portableSSDs"
        case .cardReaders: return "cardReaders"
        case .samsungStorage: return "samsungStorage"
        case .sandiskStorage: return "sandiskStorage"
        case .lexarStorage: return "lexarStorage"
        case .crucialStorage: return "crucialStorage"
        case .owcStorage: return "owcStorage"
        case .progradeReaders: return "progradeReaders"
        case .angelbirdReaders: return "angelbirdReaders"
        case .pgytechReaders: return "pgytechReaders"
        case .sonyReaders: return "sonyReaders"
        case .ipadPro: return "ipadPro"
        case .ipadAir: return "ipadAir"
        case .ipadStandard: return "ipadStandard"
        case .ipadMini: return "ipadMini"
        case .speedlights: return "speedlights"
        case .locationStrobes: return "locationStrobes"
        case .flashTriggers: return "flashTriggers"
        case .portableLEDs: return "portableLEDs"
        case .lightModifiers: return "lightModifiers"
        case .lightStands: return "lightStands"
        case .sonyLighting: return "sonyLighting"
        case .godoxLighting: return "godoxLighting"
        case .rainCovers: return "rainCovers"
        case .lensCoat: return "lensCoat"
        case .cameraBackpacks: return "cameraBackpacks"
        case .rollersHardCases: return "rollersHardCases"
        case .peakDesignWeather: return "peakDesignWeather"
        case .thinkTankWeather: return "thinkTankWeather"
        case .pelicanCases: return "pelicanCases"
        case .smallRigAccessories: return "smallRigAccessories"
        case .cameraCages: return "cameraCages"
        case .actionCages: return "actionCages"
        case .lensFilters: return "lensFilters"
        case .teleconverters: return "teleconverters"
        case .fieldMonitors: return "fieldMonitors"
        case .wirelessVideo: return "wirelessVideo"
        case .strapsClips: return "strapsClips"
        case .cablesAndTether: return "cablesAndTether"
        case .tracksideUtility: return "tracksideUtility"
        case .riggingTools: return "riggingTools"
        case .cleaningCare: return "cleaningCare"
        case .tripods: return "tripods"
        case .monopods: return "monopods"
        case .gimbals: return "gimbals"
        case .supportHeads: return "supportHeads"
        case .wirelessMics: return "wirelessMics"
        case .shotgunMics: return "shotgunMics"
        case .fieldRecorders: return "fieldRecorders"
        case .lavalierMics: return "lavalierMics"
        case .timecodeSync: return "timecodeSync"
        case .headphones: return "headphones"
        case .sonyMIMics: return "sonyMIMics"
        }
    }

    var title: String {
        switch self {
        case .all: return "All"
        case .fullFrame: return "Full-Frame"
        case .apsc: return "APS-C"
        case .cinemaVlog: return "Cinema / Vlog"
        case .actionCameras: return "Action Cameras"
        case .cameras360: return "360 / Pocket"
        case .sonyLenses: return "Sony"
        case .tamronLenses: return "Tamron"
        case .sigmaLenses: return "Sigma"
        case .viltroxLenses: return "Viltrox"
        case .samyangLenses: return "Samyang"
        case .laowaLenses: return "Laowa"
        case .gMaster: return "G Master"
        case .gSeries: return "G"
        case .feStandard: return "FE"
        case .zeiss: return "ZEISS"
        case .apscMount: return "APS-C"
        case .sonyCards: return "Sony"
        case .lexarCards: return "Lexar"
        case .sandiskCards: return "SanDisk"
        case .progradeCards: return "ProGrade"
        case .angelbirdCards: return "Angelbird"
        case .samsungCards: return "Samsung"
        case .kingstonCards: return "Kingston"
        case .cfexpressA: return "CFexpress A"
        case .cfexpressB: return "CFexpress B"
        case .sdUHSII: return "SD UHS-II"
        case .sdUHSI: return "SD UHS-I"
        case .microSD: return "microSD"
        case .nextorageCards: return "Nextorage"
        case .delkinCards: return "Delkin"
        case .owcCards: return "OWC"
        case .powerBanks: return "Power Banks"
        case .cameraBatteries: return "Batteries"
        case .chargers: return "Battery Chargers"
        case .ganChargers: return "GaN / Wall"
        case .vMountPower: return "V-Mount"
        case .powerStations: return "Power Stations"
        case .ankerPower: return "Anker"
        case .ugreenPower: return "UGREEN"
        case .nitecorePower: return "Nitecore"
        case .shargePower: return "Sharge"
        case .xiaomiPower: return "Xiaomi"
        case .smallRigPower: return "SmallRig"
        case .tiltaPower: return "Tilta"
        case .applePower: return "Apple"
        case .djiPower: return "DJI"
        case .sonyPower: return "Sony"
        case .portableSSDs: return "Portable SSDs"
        case .cardReaders: return "Card Readers"
        case .samsungStorage: return "Samsung"
        case .sandiskStorage: return "SanDisk"
        case .lexarStorage: return "Lexar"
        case .crucialStorage: return "Crucial"
        case .owcStorage: return "OWC"
        case .progradeReaders: return "ProGrade"
        case .angelbirdReaders: return "Angelbird"
        case .pgytechReaders: return "PGYTECH"
        case .sonyReaders: return "Sony"
        case .ipadPro: return "iPad Pro"
        case .ipadAir: return "iPad Air"
        case .ipadStandard: return "iPad"
        case .ipadMini: return "iPad mini"
        case .speedlights: return "Speedlights"
        case .locationStrobes: return "Strobes"
        case .flashTriggers: return "Triggers"
        case .portableLEDs: return "Portable LEDs"
        case .lightModifiers: return "Modifiers"
        case .lightStands: return "Stands"
        case .sonyLighting: return "Sony"
        case .godoxLighting: return "Godox"
        case .rainCovers: return "Rain Covers"
        case .lensCoat: return "LensCoat"
        case .cameraBackpacks: return "Backpacks"
        case .rollersHardCases: return "Rollers & Cases"
        case .peakDesignWeather: return "Peak Design"
        case .thinkTankWeather: return "Think Tank"
        case .pelicanCases: return "Pelican"
        case .smallRigAccessories: return "SmallRig"
        case .cameraCages: return "Camera Cages"
        case .actionCages: return "Action Cages"
        case .lensFilters: return "Lens Filters"
        case .teleconverters: return "Teleconverters"
        case .fieldMonitors: return "Monitors"
        case .wirelessVideo: return "Wireless Video"
        case .strapsClips: return "Straps & Clips"
        case .cablesAndTether: return "Cables & Tether"
        case .tracksideUtility: return "Trackside"
        case .riggingTools: return "Rigging & Tools"
        case .cleaningCare: return "Cleaning"
        case .tripods: return "Tripods"
        case .monopods: return "Monopods"
        case .gimbals: return "Gimbals"
        case .supportHeads: return "Support Heads"
        case .wirelessMics: return "Wireless Kits"
        case .shotgunMics: return "Shotgun Mics"
        case .fieldRecorders: return "Recorders"
        case .lavalierMics: return "Lavaliers"
        case .timecodeSync: return "Timecode"
        case .headphones: return "Headphones"
        case .sonyMIMics: return "Sony MI Shoe"
        }
    }

    static func options(for category: GearCategory?) -> [DatabaseSeriesFilter] {
        switch category {
        case .cameraBody:
            return [.all, .fullFrame, .apsc, .cinemaVlog, .actionCameras, .cameras360]
        case .lens:
            return [
                .all, .sonyLenses, .tamronLenses, .sigmaLenses, .viltroxLenses, .samyangLenses, .laowaLenses,
                .gMaster, .gSeries, .feStandard, .zeiss, .apscMount
            ]
        case .memoryCards:
            return [
                .all,
                .sonyCards, .nextorageCards, .delkinCards, .owcCards, .lexarCards, .sandiskCards, .progradeCards, .angelbirdCards, .samsungCards, .kingstonCards,
                .cfexpressA, .cfexpressB, .sdUHSII, .sdUHSI, .microSD
            ]
        case .power:
            return [
                .all, .powerBanks, .cameraBatteries, .vMountPower, .powerStations,
                .ankerPower, .ugreenPower, .nitecorePower, .shargePower, .xiaomiPower,
                .smallRigPower, .djiPower, .sonyPower
            ]
        case .chargers:
            return [
                .all, .chargers, .ganChargers,
                .ankerPower, .ugreenPower, .smallRigPower, .sonyPower, .applePower,
                .tiltaPower, .nitecorePower, .shargePower, .xiaomiPower, .djiPower
            ]
        case .storage:
            return [
                .all, .portableSSDs, .cardReaders,
                .samsungStorage, .sandiskStorage, .lexarStorage, .crucialStorage, .owcStorage,
                .progradeReaders, .angelbirdReaders, .pgytechReaders, .sonyReaders
            ]
        case .tablets:
            return [.all, .ipadPro, .ipadAir, .ipadStandard, .ipadMini]
        case .support:
            return [.all, .tripods, .monopods, .gimbals, .supportHeads]
        case .lighting:
            return [.all, .speedlights, .locationStrobes, .flashTriggers, .portableLEDs, .lightModifiers, .lightStands, .sonyLighting, .godoxLighting]
        case .audio:
            return [.all, .wirelessMics, .shotgunMics, .fieldRecorders, .lavalierMics, .timecodeSync, .headphones, .sonyMIMics]
        case .weather:
            return [.all, .rainCovers, .lensCoat, .cameraBackpacks, .rollersHardCases, .peakDesignWeather, .thinkTankWeather, .pelicanCases]
        case .accessories:
            return [
                .all, .smallRigAccessories, .cameraCages, .actionCages, .lensFilters, .teleconverters,
                .fieldMonitors, .wirelessVideo, .strapsClips, .cablesAndTether, .tracksideUtility, .riggingTools, .cleaningCare
            ]
        default:
            return []
        }
    }

    func matches(_ entry: GearCatalogEntry) -> Bool {
        switch self {
        case .all:
            return true
        case .fullFrame:
            return entry.series == "Full-Frame"
        case .apsc:
            return entry.series == "APS-C"
        case .cinemaVlog:
            return entry.series == "Cinema / Vlog"
        case .actionCameras:
            return entry.series == "Action Camera"
        case .cameras360:
            return entry.series == "360 / Pocket"
        case .sonyLenses:
            return entry.brand == "Sony"
        case .tamronLenses:
            return entry.brand == "Tamron"
        case .sigmaLenses:
            return entry.brand == "Sigma"
        case .viltroxLenses:
            return entry.brand == "Viltrox"
        case .samyangLenses:
            return entry.brand == "Samyang"
        case .laowaLenses:
            return entry.brand == "Laowa"
        case .gMaster:
            return entry.series == "G Master"
        case .gSeries:
            return entry.series == "G" || entry.series == "APS-C G"
        case .feStandard:
            return entry.series == "FE"
        case .zeiss:
            return entry.series == "ZEISS" || entry.series == "APS-C ZEISS" || entry.brand == "ZEISS"
        case .apscMount:
            return entry.series.hasPrefix("APS-C")
                || entry.specs.sensorFormat.localizedCaseInsensitiveContains("APS-C")
        case .sonyCards:
            return entry.brand == "Sony"
        case .lexarCards:
            return entry.brand == "Lexar"
        case .sandiskCards:
            return entry.brand == "SanDisk"
        case .progradeCards:
            return entry.brand == "ProGrade Digital"
        case .angelbirdCards:
            return entry.brand == "Angelbird"
        case .samsungCards:
            return entry.brand == "Samsung"
        case .kingstonCards:
            return entry.brand == "Kingston"
        case .cfexpressA:
            return entry.series == "CFexpress A"
        case .cfexpressB:
            return entry.series == "CFexpress B"
        case .sdUHSII:
            return entry.series == "SD UHS-II"
        case .sdUHSI:
            return entry.series == "SD UHS-I"
        case .microSD:
            return entry.series == "microSD"
        case .nextorageCards:
            return entry.brand == "Nextorage"
        case .delkinCards:
            return entry.brand == "Delkin Devices"
        case .owcCards:
            return entry.brand == "OWC"
        case .powerBanks:
            return entry.specs.powerKind == .powerBank
        case .cameraBatteries:
            return entry.specs.powerKind == .cameraBattery
        case .chargers:
            return entry.specs.powerKind == .charger
        case .ganChargers:
            return entry.specs.powerKind == .acAdapter
        case .vMountPower:
            return entry.series == "V-Mount Battery"
        case .powerStations:
            return entry.series == "Power Station"
        case .ankerPower:
            return entry.brand == "Anker"
        case .ugreenPower:
            return entry.brand == "UGREEN"
        case .nitecorePower:
            return entry.brand == "Nitecore"
        case .shargePower:
            return entry.brand == "Sharge"
        case .xiaomiPower:
            return entry.brand == "Xiaomi"
        case .smallRigPower:
            return entry.brand == "SmallRig"
        case .tiltaPower:
            return entry.brand == "Tilta"
        case .applePower:
            return entry.brand == "Apple"
        case .djiPower:
            return entry.brand == "DJI"
        case .sonyPower:
            return entry.brand == "Sony"
        case .portableSSDs:
            return entry.series == "Portable SSD"
        case .cardReaders:
            return !entry.specs.cardType.isEmpty
        case .samsungStorage:
            return entry.brand == "Samsung"
        case .sandiskStorage:
            return entry.brand == "SanDisk"
        case .lexarStorage:
            return entry.brand == "Lexar"
        case .crucialStorage:
            return entry.brand == "Crucial"
        case .owcStorage:
            return entry.brand == "OWC"
        case .progradeReaders:
            return entry.brand == "ProGrade Digital"
        case .angelbirdReaders:
            return entry.brand == "Angelbird"
        case .pgytechReaders:
            return entry.brand == "PGYTECH"
        case .sonyReaders:
            return entry.brand == "Sony"
        case .ipadPro:
            return entry.series == "iPad Pro"
        case .ipadAir:
            return entry.series == "iPad Air"
        case .ipadStandard:
            return entry.series == "iPad"
        case .ipadMini:
            return entry.series == "iPad mini"
        case .speedlights:
            return entry.series == "Speedlight"
        case .locationStrobes:
            return entry.series == "Location Strobe"
        case .flashTriggers:
            return entry.series == "Flash Trigger"
        case .portableLEDs:
            return entry.series == "Portable LED"
        case .lightModifiers:
            return entry.series == "Light Modifier"
        case .lightStands:
            return entry.series == "Light Stand"
        case .sonyLighting:
            return entry.brand == "Sony"
        case .godoxLighting:
            return entry.brand == "Godox"
        case .rainCovers:
            return entry.series == "Rain Cover"
        case .lensCoat:
            return entry.brand == "LensCoat"
        case .cameraBackpacks:
            return entry.series == "Camera Backpack"
        case .rollersHardCases:
            return entry.series == "Roller / Hard Case"
        case .peakDesignWeather:
            return entry.brand == "Peak Design"
        case .thinkTankWeather:
            return entry.brand == "Think Tank"
        case .pelicanCases:
            return entry.brand == "Pelican"
        case .smallRigAccessories:
            return entry.brand == "SmallRig"
        case .cameraCages:
            return entry.series == "Camera Cage"
        case .actionCages:
            return entry.series == "Action Camera Cage"
        case .lensFilters:
            return entry.series == "Lens Filter" || entry.series == "Filter Adapter"
        case .teleconverters:
            return entry.series == "Teleconverter"
        case .fieldMonitors:
            return entry.series == "Field Monitor"
        case .wirelessVideo:
            return entry.series == "Wireless Video"
        case .strapsClips:
            return entry.series == "Strap / Clip"
        case .cablesAndTether:
            return entry.series == "Cables & Tether"
        case .tracksideUtility:
            return entry.series == "Trackside / Utility"
        case .riggingTools:
            return entry.series == "Rigging / Tool"
        case .cleaningCare:
            return entry.series == "Cleaning / Care"
        case .tripods:
            return entry.series == "Tripod"
        case .monopods:
            return entry.series == "Monopod"
        case .gimbals:
            return entry.series == "Gimbal"
        case .supportHeads:
            return entry.series == "Support Head"
        case .wirelessMics:
            return entry.series == "Wireless Mic"
        case .shotgunMics:
            return entry.series == "Shotgun Mic"
        case .fieldRecorders:
            return entry.series == "Field Recorder"
        case .lavalierMics:
            return entry.series == "Lavalier Mic"
        case .timecodeSync:
            return entry.series == "Timecode Sync"
        case .headphones:
            return entry.series == "Headphones"
        case .sonyMIMics:
            return entry.brand == "Sony" && entry.category == .audio
        }
    }
}

struct GearDatabaseSectionView: View {
    @EnvironmentObject private var gearPlanner: GearPlannerStore

    @State private var searchText = ""
    @State private var selectedCategory: GearCategory? = nil
    @State private var seriesFilter: DatabaseSeriesFilter = .all
    @State private var specFilter = GearSearchFilter()
    @State private var showFilterSheet = false
    @State private var selectedDetail: SelectedCatalogID?
    @State private var showAddEntry = false
    @State private var addedBanner: String?

    private var availableCategories: [GearCategory] {
        let present = Set(gearPlanner.catalogEntries.map(\.category))
        return GearCategory.allCases.filter { present.contains($0) }
    }

    private var availableFilterOptions: GearFilterAvailableOptions {
        GearFilterAvailableOptions.from(catalogEntries: gearPlanner.catalogEntries)
    }

    private var seriesOptions: [DatabaseSeriesFilter] {
        DatabaseSeriesFilter.options(for: selectedCategory)
    }

    private var filteredEntries: [GearCatalogEntry] {
        gearPlanner.catalogEntries.filter { entry in
            if !seriesOptions.isEmpty && !seriesFilter.matches(entry) {
                return false
            }
            return specFilter.matches(
                catalogEntry: entry,
                selectedCategory: selectedCategory,
                query: searchText
            )
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            searchBarRow
            categoryFilterRow

            if !seriesOptions.isEmpty {
                seriesFilterRow
            }

            GearActiveFilterChipsBar(filter: $specFilter)

            if !gearPlanner.deletedBuiltInCatalogIDs.isEmpty {
                Button {
                    gearPlanner.restoreAllBuiltInCatalogEntries()
                } label: {
                    Card(padding: 10) {
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.uturn.backward.circle")
                                .foregroundStyle(Theme.accent)
                            Text("Restore \(gearPlanner.deletedBuiltInCatalogIDs.count) hidden built-in item(s)")
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .foregroundStyle(Theme.accent)
                            Spacer()
                        }
                    }
                }
                .buttonStyle(.plain)
            }

            if let addedBanner {
                Pill(text: addedBanner, tone: Theme.success)
            }

            if filteredEntries.isEmpty {
                Card {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("No matching gear in database")
                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                            .foregroundStyle(Theme.textPrimary)
                        Text("Try another search term, adjust filters, or tap + Add to create custom gear specs.")
                            .font(.system(size: 12, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                        if specFilter.isActive || selectedCategory != nil || !searchText.isEmpty {
                            Button("Clear Filters") {
                                searchText = ""
                                selectedCategory = nil
                                seriesFilter = .all
                                specFilter.reset()
                            }
                            .buttonStyle(SecondaryButtonStyle())
                        }
                    }
                }
            } else {
                Text("\(filteredEntries.count) item\(filteredEntries.count == 1 ? "" : "s") · Tap any item to inspect or edit specs")
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)

                ForEach(GearCategory.allCases) { category in
                    let group = filteredEntries.filter { $0.category == category }
                    if !group.isEmpty {
                        categoryGroupSection(category: category, entries: group)
                    }
                }
            }
        }
        .sheet(item: $selectedDetail) { selection in
            GearCatalogEntryDetailSheet(entryID: selection.id)
        }
        .sheet(isPresented: $showAddEntry) {
            GearCatalogEntryEditorSheet(entry: nil)
        }
        .sheet(isPresented: $showFilterSheet) {
            GearFilterSheet(
                selectedCategory: $selectedCategory,
                filter: $specFilter,
                availableCategories: availableCategories,
                availableOptions: availableFilterOptions,
                showEssentialsToggle: false,
                matchingCount: { filteredEntries.count },
                onCategoryChanged: { seriesFilter = .all }
            )
        }
    }

    private var searchBarRow: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(Theme.textSecondary)
                TextField("Search Sony, SmallRig, Xiaomi, DJI, Anker, Sigma, Lexar…", text: $searchText)
                    .font(.system(size: 13, design: .rounded))
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(10)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            GearFilterButton(activeCount: specFilter.activeFilterCount) {
                showFilterSheet = true
            }

            Button {
                showAddEntry = true
            } label: {
                Label("Add", systemImage: "plus")
            }
            .buttonStyle(SecondaryButtonStyle())
        }
    }

    private var categoryFilterRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterPill(title: "All (\(gearPlanner.catalogEntries.count))", isSelected: selectedCategory == nil) {
                    selectedCategory = nil
                    seriesFilter = .all
                }

                ForEach(availableCategories) { category in
                    let count = gearPlanner.catalogEntries.filter { $0.category == category }.count
                    filterPill(title: "\(category.shortTitle) (\(count))", isSelected: selectedCategory == category) {
                        selectedCategory = category
                        seriesFilter = .all
                    }
                }
            }
        }
    }

    private var seriesFilterRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(seriesOptions) { option in
                    filterPill(title: option.title, isSelected: seriesFilter == option) {
                        seriesFilter = option
                    }
                }
            }
        }
    }

    private func filterPill(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    Capsule().fill(isSelected ? Theme.accentSoft : Theme.surface)
                )
                .foregroundStyle(isSelected ? Theme.accent : Theme.textSecondary)
        }
        .buttonStyle(.plain)
    }

    private func categoryGroupSection(category: GearCategory, entries: [GearCatalogEntry]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: category.symbol)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.accent)
                SectionLabel(text: category.title)
                Spacer()
                Text("\(entries.count)")
                    .font(.system(size: 11, design: .rounded).monospacedDigit())
                    .foregroundStyle(Theme.textSecondary)
            }

            Card(padding: 8) {
                VStack(spacing: 0) {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                        databaseRow(entry)
                        if index < entries.count - 1 {
                            Divider().background(Theme.divider)
                        }
                    }
                }
            }
        }
    }

    private func databaseRow(_ entry: GearCatalogEntry) -> some View {
        let isEdited = gearPlanner.isModifiedBuiltInCatalogEntry(entry.id)
        let inLocker = gearPlanner.inventoryContains(catalogID: entry.id)
        let specSummary = entry.specs.inlineSummary(for: entry.category)

        return HStack(spacing: 10) {
            Button {
                selectedDetail = SelectedCatalogID(id: entry.id)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(entry.name)
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                            .foregroundStyle(Theme.textPrimary)
                            .multilineTextAlignment(.leading)

                        if !entry.modelCode.isEmpty {
                            Text(entry.modelCode)
                                .font(.system(size: 10, weight: .semibold, design: .rounded))
                                .foregroundStyle(Theme.textSecondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Theme.surfaceRaised, in: Capsule())
                        }

                        if isEdited {
                            Text("Edited")
                                .font(.system(size: 10, weight: .semibold, design: .rounded))
                                .foregroundStyle(Theme.accent)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Theme.accentSoft, in: Capsule())
                        }

                        if inLocker {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.success)
                        }
                    }

                    HStack(spacing: 6) {
                        if !specSummary.isEmpty {
                            Text(specSummary)
                                .lineLimit(1)
                        }
                        if let weight = entry.weightGrams {
                            Text("· \(GearPackingList.formattedWeight(weight))")
                        }
                    }
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                _ = gearPlanner.addCatalogEntryToInventory(entry)
                addedBanner = "Added \(entry.name) to Gear Locker"
            } label: {
                Label(inLocker ? "+1" : "Locker", systemImage: "plus")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Theme.surfaceRaised))
                    .foregroundStyle(Theme.accent)
            }
            .buttonStyle(.plain)
        }
        .padding(10)
    }
}

// MARK: - Detail Sheet

struct GearCatalogEntryDetailSheet: View {
    let entryID: UUID

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var gearPlanner: GearPlannerStore

    @State private var showEditor = false
    @State private var statusBanner: String?

    private var entry: GearCatalogEntry? {
        gearPlanner.catalogEntries.first { $0.id == entryID }
    }

    var body: some View {
        NavigationStack {
            Group {
                if let entry {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            headerCard(entry)

                            let rows = entry.specs.detailedRows(for: entry.category)
                            if !rows.isEmpty {
                                Card(padding: 14) {
                                    VStack(alignment: .leading, spacing: 8) {
                                        SectionLabel(text: "Specifications")
                                        GearSpecRowsView(category: entry.category, specs: entry.specs)
                                    }
                                }
                            }

                            if !entry.notes.isEmpty {
                                Card(padding: 14) {
                                    VStack(alignment: .leading, spacing: 6) {
                                        SectionLabel(text: "Notes")
                                        Text(entry.notes)
                                            .font(.system(size: 13, design: .rounded))
                                            .foregroundStyle(Theme.textPrimary)
                                    }
                                }
                            }

                            if let statusBanner {
                                Pill(text: statusBanner, tone: Theme.success)
                            }

                            actionsSection(entry)
                        }
                        .padding(16)
                        .padding(.bottom, 30)
                    }
                    .background { AppAppearanceBackground(appearance: .shared) }
                    .navigationTitle(entry.modelCode.isEmpty ? entry.name : entry.modelCode)
                    .navigationBarTitleDisplayMode(.inline)
                    .sheet(isPresented: $showEditor) {
                        GearCatalogEntryEditorSheet(entry: entry)
                    }
                } else {
                    ContentUnavailableView("Entry removed", systemImage: "tray")
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                if entry != nil {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Edit") { showEditor = true }
                    }
                }
            }
        }
    }

    private func headerCard(_ entry: GearCatalogEntry) -> some View {
        let inLocker = gearPlanner.inventoryContains(catalogID: entry.id)
        let isModified = gearPlanner.isModifiedBuiltInCatalogEntry(entry.id)

        return Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        if !entry.brand.isEmpty {
                            Text(entry.brand.uppercased())
                                .font(.system(size: 11, weight: .bold, design: .rounded))
                                .foregroundStyle(Theme.accent)
                        }
                        Text(entry.name)
                            .font(.system(size: 20, weight: .bold, design: .rounded))
                            .foregroundStyle(Theme.textPrimary)
                    }
                    Spacer()
                    Image(systemName: entry.category.symbol)
                        .font(.system(size: 22))
                        .foregroundStyle(Theme.accent)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Pill(text: entry.category.title, tone: Theme.accent)
                        if !entry.series.isEmpty {
                            Pill(text: entry.series)
                        }
                        if let weight = entry.weightGrams {
                            Pill(text: GearPackingList.formattedWeight(weight))
                        }
                        if isModified {
                            Pill(text: "Edited", tone: Theme.accent)
                        }
                        if inLocker {
                            Pill(text: "In Locker", tone: Theme.success)
                        }
                    }
                }
            }
        }
    }

    private func actionsSection(_ entry: GearCatalogEntry) -> some View {
        let inLocker = gearPlanner.inventoryContains(catalogID: entry.id)
        let isModified = gearPlanner.isModifiedBuiltInCatalogEntry(entry.id)

        return VStack(spacing: 10) {
            Button {
                _ = gearPlanner.addCatalogEntryToInventory(entry)
                statusBanner = "Added \(entry.name) to Gear Locker"
            } label: {
                Label(
                    inLocker ? "In Locker — Add Another Copy" : "Add to Gear Locker",
                    systemImage: "plus.circle.fill"
                )
            }
            .buttonStyle(PrimaryButtonStyle())

            if !gearPlanner.lists.isEmpty {
                Menu {
                    ForEach(gearPlanner.lists) { list in
                        Button {
                            gearPlanner.addCatalogEntry(entry, to: list.id)
                            statusBanner = "Added to \(list.title)"
                        } label: {
                            Label(list.title, systemImage: "checklist")
                        }
                    }
                } label: {
                    HStack {
                        Label("Add to Packing List…", systemImage: "checklist")
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 11))
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(SecondaryButtonStyle())
            }

            Button {
                showEditor = true
            } label: {
                Label("Edit Specs & Details", systemImage: "slider.horizontal.3")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(SecondaryButtonStyle())

            if isModified {
                Button(role: .destructive) {
                    gearPlanner.resetBuiltInCatalogEntry(id: entry.id)
                    statusBanner = "Restored built-in default specs"
                } label: {
                    Text("Reset to Built-In Defaults")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.danger)
                        .padding(.top, 4)
                }
            }
        }
    }
}

// MARK: - Database Entry Editor Sheet

struct GearCatalogEntryEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var gearPlanner: GearPlannerStore

    let entry: GearCatalogEntry?

    @State private var brand: String
    @State private var name: String
    @State private var modelCode: String
    @State private var series: String
    @State private var category: GearCategory
    @State private var defaultQuantity: Int
    @State private var weightText: String
    @State private var notes: String
    @State private var specs: GearSpecs

    init(entry: GearCatalogEntry?) {
        self.entry = entry
        _brand = State(initialValue: entry?.brand ?? "")
        _name = State(initialValue: entry?.name ?? "")
        _modelCode = State(initialValue: entry?.modelCode ?? "")
        _series = State(initialValue: entry?.series ?? "")
        _category = State(initialValue: entry?.category ?? .cameraBody)
        _defaultQuantity = State(initialValue: entry?.defaultQuantity ?? 1)
        _weightText = State(initialValue: entry?.weightGrams.map(String.init) ?? "")
        _notes = State(initialValue: entry?.notes ?? "")
        _specs = State(initialValue: entry?.specs ?? GearSpecs())
    }

    private var isBuiltIn: Bool {
        guard let entry else { return false }
        return gearPlanner.isBuiltInCatalogEntry(entry.id)
    }

    private var isModifiedBuiltIn: Bool {
        guard let entry else { return false }
        return gearPlanner.isModifiedBuiltInCatalogEntry(entry.id)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Gear Identity") {
                    TextField("Brand (e.g. Sony, Tamron, Sigma, Lexar, Apple, PGYTECH)", text: $brand)
                    TextField("Model name", text: $name)
                    TextField("Model code (optional, e.g. ILCE-7RM6)", text: $modelCode)
                    TextField("Series / line (optional, e.g. G Master)", text: $series)
                    Picker("Category", selection: $category) {
                        ForEach(GearCategory.allCases) { cat in
                            Label(cat.title, systemImage: cat.symbol).tag(cat)
                        }
                    }
                    Stepper("Default quantity: \(defaultQuantity)", value: $defaultQuantity, in: 1...20)
                    TextField("Weight in grams (optional)", text: $weightText)
                        .keyboardType(.numberPad)
                }

                GearSpecsEditorSection(category: category, specs: $specs)

                Section("Notes") {
                    TextField("Notes (optional)", text: $notes, axis: .vertical)
                        .lineLimit(2...5)
                }

                if let entry {
                    Section {
                        if isModifiedBuiltIn {
                            Button("Reset to Built-In Defaults") {
                                gearPlanner.resetBuiltInCatalogEntry(id: entry.id)
                                dismiss()
                            }
                        }
                        Button(isBuiltIn ? "Hide from Database" : "Delete from Database", role: .destructive) {
                            gearPlanner.deleteCatalogEntry(id: entry.id)
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(entry == nil ? "Add to Database" : "Edit Database Item")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let weight = Int(weightText.trimmingCharacters(in: .whitespacesAndNewlines))
                        let updated = GearCatalogEntry(
                            id: entry?.id ?? UUID(),
                            brand: brand,
                            name: name,
                            modelCode: modelCode,
                            series: series,
                            category: category,
                            defaultQuantity: defaultQuantity,
                            weightGrams: weight,
                            notes: notes,
                            specs: specs,
                            isBuiltIn: isBuiltIn
                        )
                        gearPlanner.upsertCatalogEntry(updated)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

// MARK: - Database Picker Sheet (Fill into Locker / Checklist Item)

struct GearDatabasePickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var gearPlanner: GearPlannerStore

    let onSelect: (GearCatalogEntry) -> Void

    @State private var searchText = ""
    @State private var selectedCategory: GearCategory?
    @State private var specFilter = GearSearchFilter()
    @State private var showFilterSheet = false

    init(initialCategory: GearCategory? = nil, onSelect: @escaping (GearCatalogEntry) -> Void) {
        self.onSelect = onSelect
        _selectedCategory = State(initialValue: initialCategory)
    }

    private var availableCategories: [GearCategory] {
        let present = Set(gearPlanner.catalogEntries.map(\.category))
        return GearCategory.allCases.filter { present.contains($0) }
    }

    private var availableFilterOptions: GearFilterAvailableOptions {
        GearFilterAvailableOptions.from(catalogEntries: gearPlanner.catalogEntries)
    }

    private var filtered: [GearCatalogEntry] {
        gearPlanner.catalogEntries.filter { entry in
            specFilter.matches(
                catalogEntry: entry,
                selectedCategory: selectedCategory,
                query: searchText
            )
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                pickerFilterChip(title: "All", selected: selectedCategory == nil) {
                                    selectedCategory = nil
                                }
                                ForEach(availableCategories) { category in
                                    pickerFilterChip(title: category.shortTitle, selected: selectedCategory == category) {
                                        selectedCategory = category
                                    }
                                }
                            }
                            .padding(.vertical, 2)
                        }

                        if specFilter.isActive {
                            GearActiveFilterChipsBar(filter: $specFilter)
                        }
                    }
                }

                ForEach(filtered) { entry in
                    Button {
                        onSelect(entry)
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(entry.name)
                                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                                    .foregroundStyle(Theme.textPrimary)
                                if !entry.modelCode.isEmpty {
                                    Text(entry.modelCode)
                                        .font(.system(size: 11, design: .rounded))
                                        .foregroundStyle(Theme.textSecondary)
                                }
                            }
                            let summary = entry.specs.inlineSummary(for: entry.category)
                            HStack(spacing: 6) {
                                Text(entry.category.shortTitle)
                                if !summary.isEmpty {
                                    Text("· \(summary)")
                                        .lineLimit(1)
                                }
                                if let weight = entry.weightGrams {
                                    Text("· \(GearPackingList.formattedWeight(weight))")
                                }
                            }
                            .font(.system(size: 11, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .searchable(text: $searchText, prompt: "Search cameras, lenses, readers, iPads, cards…")
            .navigationTitle("Fill from Database")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showFilterSheet = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: specFilter.isActive
                                  ? "line.3.horizontal.decrease.circle.fill"
                                  : "line.3.horizontal.decrease.circle")
                            Text(specFilter.isActive ? "Filters (\(specFilter.activeFilterCount))" : "Filters")
                        }
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                    }
                }
            }
            .sheet(isPresented: $showFilterSheet) {
                GearFilterSheet(
                    selectedCategory: $selectedCategory,
                    filter: $specFilter,
                    availableCategories: availableCategories,
                    availableOptions: availableFilterOptions,
                    showEssentialsToggle: false,
                    matchingCount: { filtered.count }
                )
            }
        }
    }

    private func pickerFilterChip(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.system(size: 12, weight: .semibold, design: .rounded))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(selected ? Theme.accentSoft : Theme.surfaceRaised))
            .foregroundStyle(selected ? Theme.accent : Theme.textSecondary)
            .buttonStyle(.plain)
    }
}
