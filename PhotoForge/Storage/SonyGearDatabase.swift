import CryptoKit
import Foundation

enum SonyGearDatabase {
    static func deterministicUUID(seed: String) -> UUID {
        var hasher = SHA256()
        var mutableSeed = seed
        mutableSeed.withUTF8 { utf8 in
            hasher.update(bufferPointer: UnsafeRawBufferPointer(utf8))
        }
        let digest = hasher.finalize()
        return digest.withUnsafeBytes { raw in
            let b = raw.bindMemory(to: UInt8.self)
            // RFC 4122 version 4/variant bits so every UUID is valid and deterministic.
            let b6 = (b[6] & 0x0F) | 0x40
            let b8 = (b[8] & 0x3F) | 0x80
            let uuidTuple: uuid_t = (
                b[0], b[1], b[2], b[3],
                b[4], b[5], b6, b[7],
                b8, b[9], b[10], b[11],
                b[12], b[13], b[14], b[15]
            )
            return UUID(uuid: uuidTuple)
        }
    }

    static let allEntries: [GearCatalogEntry] = (
        fullFrameCameras
        + apscAndCinemaCameras
        + fePrimeLenses
        + feZoomLensesAndTeleconverters
        + apscLenses
        + batteriesAndPower
        + memoryCardsAndReaders
    )

    static let byID: [UUID: GearCatalogEntry] = Dictionary(
        uniqueKeysWithValues: allEntries.map { ($0.id, $0) }
    )

    // MARK: - Compact Typed Builders

    private static func camera(
        seed: String,
        name: String,
        modelCode: String,
        series: String,
        mp: Double,
        fps: Double,
        sensor: String = "Full-Frame",
        ibis: Double? = nil,
        cards: String,
        battery: String,
        weightGrams: Int,
        year: Int,
        notes: String = ""
    ) -> GearCatalogEntry {
        GearCatalogEntry(
            id: deterministicUUID(seed: "sony.camera.\(seed)"),
            brand: "Sony",
            name: name,
            modelCode: modelCode,
            series: series,
            category: .cameraBody,
            defaultQuantity: 1,
            weightGrams: weightGrams,
            notes: notes,
            specs: GearSpecs(
                megapixels: mp,
                burstRateFPS: fps,
                mountSystem: "Sony E",
                sensorFormat: sensor,
                cardSlots: cards,
                batteryModel: battery,
                stabilizationStops: ibis,
                releaseYear: year
            ),
            isBuiltIn: true
        )
    }

    private static func lens(
        seed: String,
        name: String,
        modelCode: String,
        series: String,
        focalMin: Double,
        focalMax: Double? = nil,
        apertureWide: Double,
        apertureTele: Double? = nil,
        sensor: String = "Full-Frame",
        filterMM: Double? = nil,
        oss: Bool = false,
        mfdMeters: Double? = nil,
        weightGrams: Int,
        year: Int? = nil,
        notes: String = ""
    ) -> GearCatalogEntry {
        GearCatalogEntry(
            id: deterministicUUID(seed: "sony.lens.\(seed)"),
            brand: "Sony",
            name: name,
            modelCode: modelCode,
            series: series,
            category: .lens,
            defaultQuantity: 1,
            weightGrams: weightGrams,
            notes: notes,
            specs: GearSpecs(
                mountSystem: "Sony E",
                sensorFormat: sensor,
                releaseYear: year,
                focalLengthMinMM: focalMin,
                focalLengthMaxMM: focalMax ?? focalMin,
                maxApertureWide: apertureWide,
                maxApertureTele: apertureTele,
                filterThreadMM: filterMM,
                opticalStabilization: oss,
                minFocusDistanceMeters: mfdMeters
            ),
            isBuiltIn: true
        )
    }

    private static func battery(
        seed: String,
        name: String,
        modelCode: String,
        mAh: Int,
        wh: Double,
        voltage: Double,
        weightGrams: Int,
        notes: String = ""
    ) -> GearCatalogEntry {
        GearCatalogEntry(
            id: deterministicUUID(seed: "sony.power.\(seed)"),
            brand: "Sony",
            name: name,
            modelCode: modelCode,
            series: "InfoLITHIUM",
            category: .power,
            defaultQuantity: 1,
            weightGrams: weightGrams,
            notes: notes,
            specs: GearSpecs(
                powerKind: .cameraBattery,
                batteryType: modelCode,
                capacityMAh: mAh,
                energyCapacityWh: wh,
                voltageV: voltage
            ),
            isBuiltIn: true
        )
    }

    private static func charger(
        seed: String,
        name: String,
        modelCode: String,
        batteryFit: String,
        watts: Int?,
        weightGrams: Int,
        notes: String = ""
    ) -> GearCatalogEntry {
        GearCatalogEntry(
            id: deterministicUUID(seed: "sony.charger.\(seed)"),
            brand: "Sony",
            name: name,
            modelCode: modelCode,
            series: "Chargers",
            category: .chargers,
            defaultQuantity: 1,
            weightGrams: weightGrams,
            notes: notes,
            specs: GearSpecs(
                powerKind: .charger,
                batteryType: batteryFit,
                maxOutputWatts: watts
            ),
            isBuiltIn: true
        )
    }

    private static func card(
        seed: String,
        name: String,
        modelCode: String,
        series: String,
        cardType: String,
        capacityGB: Int,
        readMBs: Int,
        writeMBs: Int,
        speedClass: String,
        weightGrams: Int = 2,
        notes: String = ""
    ) -> GearCatalogEntry {
        GearCatalogEntry(
            id: deterministicUUID(seed: "sony.card.\(seed)"),
            brand: "Sony",
            name: name,
            modelCode: modelCode,
            series: series,
            category: .memoryCards,
            defaultQuantity: 1,
            weightGrams: weightGrams,
            notes: notes,
            specs: GearSpecs(
                cardType: cardType,
                capacityGB: capacityGB,
                readSpeedMBs: readMBs,
                writeSpeedMBs: writeMBs,
                speedClass: speedClass
            ),
            isBuiltIn: true
        )
    }

    private static func reader(
        seed: String,
        name: String,
        modelCode: String,
        interfaceType: String,
        weightGrams: Int,
        notes: String = ""
    ) -> GearCatalogEntry {
        GearCatalogEntry(
            id: deterministicUUID(seed: "sony.reader.\(seed)"),
            brand: "Sony",
            name: name,
            modelCode: modelCode,
            series: "Card Readers",
            category: .storage,
            defaultQuantity: 1,
            weightGrams: weightGrams,
            notes: notes,
            specs: GearSpecs(interfaceType: interfaceType),
            isBuiltIn: true
        )
    }

    // MARK: - 1. Full-Frame Mirrorless & Cinema E-Mount Bodies (2013 - 2026)

    static let fullFrameCameras: [GearCatalogEntry] = [
        // Alpha 1 Flagship
        camera(seed: "ilce-1m2", name: "Sony α1 II", modelCode: "ILCE-1M2", series: "Full-Frame",
               mp: 50.1, fps: 30, ibis: 8.5, cards: "2× CFexpress A / SD UHS-II", battery: "NP-FZ100",
               weightGrams: 743, year: 2024, notes: "Stacked Exmor RS, AI processing unit, 8K 30p"),
        camera(seed: "ilce-1", name: "Sony α1", modelCode: "ILCE-1", series: "Full-Frame",
               mp: 50.1, fps: 30, ibis: 5.5, cards: "2× CFexpress A / SD UHS-II", battery: "NP-FZ100",
               weightGrams: 737, year: 2021, notes: "Stacked Exmor RS, 8K 30p"),

        // Alpha 7R Resolution Series
        camera(seed: "ilce-7rm6", name: "Sony α7R VI", modelCode: "ILCE-7RM6", series: "Full-Frame",
               mp: 66.8, fps: 30, ibis: 8.5, cards: "2× CFexpress A / SD UHS-II", battery: "NP-SA100",
               weightGrams: 713, year: 2026, notes: "66.8 MP fully stacked Exmor RS, blackout-free 30 fps, 8K 30p"),
        camera(seed: "ilce-7rm5", name: "Sony α7R V", modelCode: "ILCE-7RM5", series: "Full-Frame",
               mp: 61.0, fps: 10, ibis: 8.0, cards: "2× CFexpress A / SD UHS-II", battery: "NP-FZ100",
               weightGrams: 723, year: 2022, notes: "AI processing unit, 4-axis vari-angle LCD"),
        camera(seed: "ilce-7rm4a", name: "Sony α7R IVA", modelCode: "ILCE-7RM4A", series: "Full-Frame",
               mp: 61.0, fps: 10, ibis: 5.5, cards: "2× SD UHS-II", battery: "NP-FZ100",
               weightGrams: 665, year: 2021, notes: "Upgraded 2.36M-dot LCD"),
        camera(seed: "ilce-7rm4", name: "Sony α7R IV", modelCode: "ILCE-7RM4", series: "Full-Frame",
               mp: 61.0, fps: 10, ibis: 5.5, cards: "2× SD UHS-II", battery: "NP-FZ100",
               weightGrams: 665, year: 2019),
        camera(seed: "ilce-7rm3a", name: "Sony α7R IIIA", modelCode: "ILCE-7RM3A", series: "Full-Frame",
               mp: 42.4, fps: 10, ibis: 5.5, cards: "SD UHS-II + SD UHS-I", battery: "NP-FZ100",
               weightGrams: 657, year: 2021, notes: "Upgraded 2.36M-dot LCD"),
        camera(seed: "ilce-7rm3", name: "Sony α7R III", modelCode: "ILCE-7RM3", series: "Full-Frame",
               mp: 42.4, fps: 10, ibis: 5.5, cards: "SD UHS-II + SD UHS-I", battery: "NP-FZ100",
               weightGrams: 657, year: 2017),
        camera(seed: "ilce-7rm2", name: "Sony α7R II", modelCode: "ILCE-7RM2", series: "Full-Frame",
               mp: 42.4, fps: 5, ibis: 4.5, cards: "1× SD UHS-I / MS", battery: "NP-FW50",
               weightGrams: 625, year: 2015),
        camera(seed: "ilce-7r", name: "Sony α7R", modelCode: "ILCE-7R", series: "Full-Frame",
               mp: 36.4, fps: 4, ibis: nil, cards: "1× SD UHS-I / MS", battery: "NP-FW50",
               weightGrams: 465, year: 2013, notes: "Original no-AA high-res full-frame E-mount body"),

        // Alpha 7 Hybrid Series
        camera(seed: "ilce-7m5", name: "Sony α7 V", modelCode: "ILCE-7M5", series: "Full-Frame",
               mp: 33.0, fps: 30, ibis: 7.5, cards: "1× CFexpress A / SD UHS-II + 1× SD UHS-II", battery: "NP-FZ100",
               weightGrams: 695, year: 2025, notes: "Partially stacked Exmor RS CMOS, BIONZ XR2 + AI, Pre-Capture"),
        camera(seed: "ilce-7m4", name: "Sony α7 IV", modelCode: "ILCE-7M4", series: "Full-Frame",
               mp: 33.0, fps: 10, ibis: 5.5, cards: "1× CFexpress A / SD UHS-II + 1× SD UHS-II", battery: "NP-FZ100",
               weightGrams: 658, year: 2021),
        camera(seed: "ilce-7m3", name: "Sony α7 III", modelCode: "ILCE-7M3", series: "Full-Frame",
               mp: 24.2, fps: 10, ibis: 5.0, cards: "SD UHS-II + SD UHS-I", battery: "NP-FZ100",
               weightGrams: 650, year: 2018),
        camera(seed: "ilce-7m2", name: "Sony α7 II", modelCode: "ILCE-7M2", series: "Full-Frame",
               mp: 24.3, fps: 5, ibis: 4.5, cards: "1× SD UHS-I / MS", battery: "NP-FW50",
               weightGrams: 599, year: 2014, notes: "First full-frame Sony body with 5-axis IBIS"),
        camera(seed: "ilce-7", name: "Sony α7", modelCode: "ILCE-7", series: "Full-Frame",
               mp: 24.3, fps: 5, ibis: nil, cards: "1× SD UHS-I / MS", battery: "NP-FW50",
               weightGrams: 474, year: 2013, notes: "Original full-frame E-mount mirrorless camera"),

        // Alpha 9 High-Speed Action Series
        camera(seed: "ilce-9m3", name: "Sony α9 III", modelCode: "ILCE-9M3", series: "Full-Frame",
               mp: 24.6, fps: 120, ibis: 8.0, cards: "2× CFexpress A / SD UHS-II", battery: "NP-FZ100",
               weightGrams: 702, year: 2023, notes: "Global shutter full-frame stacked CMOS, Pre-Capture"),
        camera(seed: "ilce-9m2", name: "Sony α9 II", modelCode: "ILCE-9M2", series: "Full-Frame",
               mp: 24.2, fps: 20, ibis: 5.5, cards: "2× SD UHS-II", battery: "NP-FZ100",
               weightGrams: 678, year: 2019),
        camera(seed: "ilce-9", name: "Sony α9", modelCode: "ILCE-9", series: "Full-Frame",
               mp: 24.2, fps: 20, ibis: 5.0, cards: "SD UHS-II + SD UHS-I", battery: "NP-FZ100",
               weightGrams: 673, year: 2017),

        // Alpha 7S Video & Low-Light Series
        camera(seed: "ilce-7sm3", name: "Sony α7S III", modelCode: "ILCE-7SM3", series: "Full-Frame",
               mp: 12.1, fps: 10, ibis: 5.5, cards: "2× CFexpress A / SD UHS-II", battery: "NP-FZ100",
               weightGrams: 699, year: 2020, notes: "4K 120p 10-bit 4:2:2"),
        camera(seed: "ilce-7sm2", name: "Sony α7S II", modelCode: "ILCE-7SM2", series: "Full-Frame",
               mp: 12.2, fps: 5, ibis: 4.5, cards: "1× SD UHS-I / MS", battery: "NP-FW50",
               weightGrams: 627, year: 2015),
        camera(seed: "ilce-7s", name: "Sony α7S", modelCode: "ILCE-7S", series: "Full-Frame",
               mp: 12.2, fps: 5, ibis: nil, cards: "1× SD UHS-I / MS", battery: "NP-FW50",
               weightGrams: 489, year: 2014),

        // Alpha 7C Compact Full-Frame Series
        camera(seed: "ilce-7cr", name: "Sony α7CR", modelCode: "ILCE-7CR", series: "Full-Frame",
               mp: 61.0, fps: 8, ibis: 7.0, cards: "1× SD UHS-II", battery: "NP-FZ100",
               weightGrams: 515, year: 2023),
        camera(seed: "ilce-7cm2", name: "Sony α7C II", modelCode: "ILCE-7CM2", series: "Full-Frame",
               mp: 33.0, fps: 10, ibis: 7.0, cards: "1× SD UHS-II", battery: "NP-FZ100",
               weightGrams: 514, year: 2023),
        camera(seed: "ilce-7c", name: "Sony α7C", modelCode: "ILCE-7C", series: "Full-Frame",
               mp: 24.2, fps: 10, ibis: 5.0, cards: "1× SD UHS-II", battery: "NP-FZ100",
               weightGrams: 509, year: 2020),

        // Full-Frame Cinema & Vlog Line
        camera(seed: "ilme-fx5", name: "Sony FX5 Cinema Line", modelCode: "ILME-FX5", series: "Cinema / Vlog",
               mp: 16.6, fps: 10, ibis: 8.5, cards: "2× CFexpress A / SD UHS-II", battery: "NP-SA100",
               weightGrams: 734, year: 2026, notes: "16.6 MP stacked full-frame sensor, 5K60 Open Gate / 4K120, internal RAW"),
        camera(seed: "ilme-fx2", name: "Sony FX2 Cinema Line", modelCode: "ILME-FX2", series: "Cinema / Vlog",
               mp: 33.0, fps: 10, ibis: 5.5, cards: "1× CFexpress A / SD UHS-II + 1× SD UHS-II", battery: "NP-FZ100",
               weightGrams: 679, year: 2025, notes: "Hybrid full-frame cinema body with built-in tiltable EVF"),
        camera(seed: "ilme-fx3", name: "Sony FX3 / FX3A Cinema Line", modelCode: "ILME-FX3", series: "Cinema / Vlog",
               mp: 12.1, fps: 10, ibis: 5.5, cards: "2× CFexpress A / SD UHS-II", battery: "NP-FZ100",
               weightGrams: 715, year: 2021, notes: "Compact full-frame Cinema Line body with active cooling"),
        camera(seed: "zv-e1", name: "Sony ZV-E1", modelCode: "ZV-E1", series: "Cinema / Vlog",
               mp: 12.1, fps: 10, ibis: 5.0, cards: "1× SD UHS-II", battery: "NP-FZ100",
               weightGrams: 483, year: 2023, notes: "Ultralight full-frame vlog & low-light E-mount body"),
    ]

    // MARK: - 2. APS-C Alpha & Cinema E-Mount Bodies (2014 - 2024)

    static let apscAndCinemaCameras: [GearCatalogEntry] = [
        camera(seed: "ilce-6700", name: "Sony α6700", modelCode: "ILCE-6700", series: "APS-C",
               mp: 26.0, fps: 11, sensor: "APS-C", ibis: 5.0, cards: "1× SD UHS-II", battery: "NP-FZ100",
               weightGrams: 493, year: 2023, notes: "AI processing unit, 4K 120p"),
        camera(seed: "ilce-6600", name: "Sony α6600", modelCode: "ILCE-6600", series: "APS-C",
               mp: 24.2, fps: 11, sensor: "APS-C", ibis: 5.0, cards: "1× SD UHS-I / MS", battery: "NP-FZ100",
               weightGrams: 503, year: 2019),
        camera(seed: "ilce-6500", name: "Sony α6500", modelCode: "ILCE-6500", series: "APS-C",
               mp: 24.2, fps: 11, sensor: "APS-C", ibis: 5.0, cards: "1× SD UHS-I / MS", battery: "NP-FW50",
               weightGrams: 453, year: 2016),
        camera(seed: "ilce-6400", name: "Sony α6400", modelCode: "ILCE-6400", series: "APS-C",
               mp: 24.2, fps: 11, sensor: "APS-C", ibis: nil, cards: "1× SD UHS-I / MS", battery: "NP-FW50",
               weightGrams: 403, year: 2019),
        camera(seed: "ilce-6300", name: "Sony α6300", modelCode: "ILCE-6300", series: "APS-C",
               mp: 24.2, fps: 11, sensor: "APS-C", ibis: nil, cards: "1× SD UHS-I / MS", battery: "NP-FW50",
               weightGrams: 404, year: 2016),
        camera(seed: "ilce-6100", name: "Sony α6100", modelCode: "ILCE-6100", series: "APS-C",
               mp: 24.2, fps: 11, sensor: "APS-C", ibis: nil, cards: "1× SD UHS-I / MS", battery: "NP-FW50",
               weightGrams: 396, year: 2019),
        camera(seed: "ilce-6000", name: "Sony α6000", modelCode: "ILCE-6000", series: "APS-C",
               mp: 24.3, fps: 11, sensor: "APS-C", ibis: nil, cards: "1× SD UHS-I / MS", battery: "NP-FW50",
               weightGrams: 344, year: 2014),
        camera(seed: "ilce-5100", name: "Sony α5100", modelCode: "ILCE-5100", series: "APS-C",
               mp: 24.3, fps: 6, sensor: "APS-C", ibis: nil, cards: "1× SD UHS-I / MS", battery: "NP-FW50",
               weightGrams: 283, year: 2014),
        camera(seed: "ilce-5000", name: "Sony α5000", modelCode: "ILCE-5000", series: "APS-C",
               mp: 20.1, fps: 3.5, sensor: "APS-C", ibis: nil, cards: "1× SD UHS-I / MS", battery: "NP-FW50",
               weightGrams: 269, year: 2014),
        camera(seed: "zv-e10m2", name: "Sony ZV-E10 II", modelCode: "ZV-E10M2", series: "Cinema / Vlog",
               mp: 26.0, fps: 11, sensor: "APS-C", ibis: nil, cards: "1× SD UHS-II", battery: "NP-FZ100",
               weightGrams: 377, year: 2024, notes: "26 MP Exmor R CMOS, 4K 60p 10-bit 4:2:2"),
        camera(seed: "zv-e10", name: "Sony ZV-E10", modelCode: "ZV-E10", series: "Cinema / Vlog",
               mp: 24.2, fps: 11, sensor: "APS-C", ibis: nil, cards: "1× SD UHS-I", battery: "NP-FW50",
               weightGrams: 343, year: 2021),
        camera(seed: "ilme-fx30", name: "Sony FX30 Cinema Line", modelCode: "ILME-FX30", series: "Cinema / Vlog",
               mp: 26.1, fps: 11, sensor: "APS-C / Super35", ibis: 5.5, cards: "2× CFexpress A / SD UHS-II", battery: "NP-FZ100",
               weightGrams: 646, year: 2022, notes: "Dual Base ISO Super35 Cinema Line body"),
    ]

    // MARK: - 3. First-Party Sony FE Full-Frame Primes

    static let fePrimeLenses: [GearCatalogEntry] = [
        lens(seed: "sel14f18gm", name: "Sony FE 14mm f/1.8 GM", modelCode: "SEL14F18GM", series: "G Master",
             focalMin: 14, apertureWide: 1.8, filterMM: nil, mfdMeters: 0.25, weightGrams: 460, year: 2021, notes: "Rear gel filter holder"),
        lens(seed: "sel16f18g", name: "Sony FE 16mm f/1.8 G", modelCode: "SEL16F18G", series: "G",
             focalMin: 16, apertureWide: 1.8, filterMM: 67, mfdMeters: 0.15, weightGrams: 304, year: 2025),
        lens(seed: "sel20f18g", name: "Sony FE 20mm f/1.8 G", modelCode: "SEL20F18G", series: "G",
             focalMin: 20, apertureWide: 1.8, filterMM: 67, mfdMeters: 0.19, weightGrams: 373, year: 2020),
        lens(seed: "sel24f14gm", name: "Sony FE 24mm f/1.4 GM", modelCode: "SEL24F14GM", series: "G Master",
             focalMin: 24, apertureWide: 1.4, filterMM: 67, mfdMeters: 0.24, weightGrams: 445, year: 2018),
        lens(seed: "sel24f28g", name: "Sony FE 24mm f/2.8 G", modelCode: "SEL24F28G", series: "G",
             focalMin: 24, apertureWide: 2.8, filterMM: 49, mfdMeters: 0.24, weightGrams: 162, year: 2021),
        lens(seed: "sel28f20", name: "Sony FE 28mm f/2", modelCode: "SEL28F20", series: "FE",
             focalMin: 28, apertureWide: 2.0, filterMM: 49, mfdMeters: 0.29, weightGrams: 200, year: 2015),
        lens(seed: "sel35f14gm", name: "Sony FE 35mm f/1.4 GM", modelCode: "SEL35F14GM", series: "G Master",
             focalMin: 35, apertureWide: 1.4, filterMM: 67, mfdMeters: 0.27, weightGrams: 524, year: 2021),
        lens(seed: "sel35f14z", name: "Sony Distagon T* FE 35mm f/1.4 ZA", modelCode: "SEL35F14Z", series: "ZEISS",
             focalMin: 35, apertureWide: 1.4, filterMM: 72, mfdMeters: 0.30, weightGrams: 630, year: 2015),
        lens(seed: "sel35f18f", name: "Sony FE 35mm f/1.8", modelCode: "SEL35F18F", series: "FE",
             focalMin: 35, apertureWide: 1.8, filterMM: 55, mfdMeters: 0.22, weightGrams: 280, year: 2019),
        lens(seed: "sel35f28z", name: "Sony Sonnar T* FE 35mm f/2.8 ZA", modelCode: "SEL35F28Z", series: "ZEISS",
             focalMin: 35, apertureWide: 2.8, filterMM: 49, mfdMeters: 0.35, weightGrams: 120, year: 2013),
        lens(seed: "sel40f25g", name: "Sony FE 40mm f/2.5 G", modelCode: "SEL40F25G", series: "G",
             focalMin: 40, apertureWide: 2.5, filterMM: 49, mfdMeters: 0.28, weightGrams: 173, year: 2021),
        lens(seed: "sel50f12gm", name: "Sony FE 50mm f/1.2 GM", modelCode: "SEL50F12GM", series: "G Master",
             focalMin: 50, apertureWide: 1.2, filterMM: 72, mfdMeters: 0.40, weightGrams: 778, year: 2021),
        lens(seed: "sel50f14gm", name: "Sony FE 50mm f/1.4 GM", modelCode: "SEL50F14GM", series: "G Master",
             focalMin: 50, apertureWide: 1.4, filterMM: 67, mfdMeters: 0.41, weightGrams: 516, year: 2023),
        lens(seed: "sel50f14z", name: "Sony Planar T* FE 50mm f/1.4 ZA", modelCode: "SEL50F14Z", series: "ZEISS",
             focalMin: 50, apertureWide: 1.4, filterMM: 72, mfdMeters: 0.45, weightGrams: 778, year: 2016),
        lens(seed: "sel50f18f", name: "Sony FE 50mm f/1.8", modelCode: "SEL50F18F", series: "FE",
             focalMin: 50, apertureWide: 1.8, filterMM: 49, mfdMeters: 0.45, weightGrams: 186, year: 2016),
        lens(seed: "sel50f25g", name: "Sony FE 50mm f/2.5 G", modelCode: "SEL50F25G", series: "G",
             focalMin: 50, apertureWide: 2.5, filterMM: 49, mfdMeters: 0.35, weightGrams: 174, year: 2021),
        lens(seed: "sel50m28", name: "Sony FE 50mm f/2.8 Macro", modelCode: "SEL50M28", series: "FE",
             focalMin: 50, apertureWide: 2.8, filterMM: 55, mfdMeters: 0.16, weightGrams: 236, year: 2016),
        lens(seed: "sel55f18z", name: "Sony Sonnar T* FE 55mm f/1.8 ZA", modelCode: "SEL55F18Z", series: "ZEISS",
             focalMin: 55, apertureWide: 1.8, filterMM: 49, mfdMeters: 0.50, weightGrams: 281, year: 2013),
        lens(seed: "sel85f14gm2", name: "Sony FE 85mm f/1.4 GM II", modelCode: "SEL85F14GM2", series: "G Master",
             focalMin: 85, apertureWide: 1.4, filterMM: 77, mfdMeters: 0.80, weightGrams: 642, year: 2024),
        lens(seed: "sel85f14gm", name: "Sony FE 85mm f/1.4 GM", modelCode: "SEL85F14GM", series: "G Master",
             focalMin: 85, apertureWide: 1.4, filterMM: 77, mfdMeters: 0.80, weightGrams: 820, year: 2016),
        lens(seed: "sel85f18", name: "Sony FE 85mm f/1.8", modelCode: "SEL85F18", series: "FE",
             focalMin: 85, apertureWide: 1.8, filterMM: 67, mfdMeters: 0.80, weightGrams: 371, year: 2017),
        lens(seed: "sel90m28g", name: "Sony FE 90mm f/2.8 Macro G OSS", modelCode: "SEL90M28G", series: "G",
             focalMin: 90, apertureWide: 2.8, filterMM: 62, oss: true, mfdMeters: 0.28, weightGrams: 602, year: 2015),
        lens(seed: "sel100m28gm", name: "Sony FE 100mm f/2.8 Macro GM OSS", modelCode: "SEL100M28GM", series: "G Master",
             focalMin: 100, apertureWide: 2.8, filterMM: 67, oss: true, mfdMeters: 0.26, weightGrams: 646, year: 2025, notes: "1.4× macro reproduction, 1.4×/2× teleconverter compatible"),
        lens(seed: "sel100f28gm", name: "Sony FE 100mm f/2.8 STF GM OSS", modelCode: "SEL100F28GM", series: "G Master",
             focalMin: 100, apertureWide: 2.8, filterMM: 72, oss: true, mfdMeters: 0.57, weightGrams: 700, year: 2017),
        lens(seed: "sel135f18gm", name: "Sony FE 135mm f/1.8 GM", modelCode: "SEL135F18GM", series: "G Master",
             focalMin: 135, apertureWide: 1.8, filterMM: 82, mfdMeters: 0.70, weightGrams: 950, year: 2019),
        lens(seed: "sel300f28gm", name: "Sony FE 300mm f/2.8 GM OSS", modelCode: "SEL300F28GM", series: "G Master",
             focalMin: 300, apertureWide: 2.8, filterMM: 40.5, oss: true, mfdMeters: 2.00, weightGrams: 1470, year: 2023, notes: "Uses 40.5mm drop-in rear filters"),
        lens(seed: "sel400f28gm", name: "Sony FE 400mm f/2.8 GM OSS", modelCode: "SEL400F28GM", series: "G Master",
             focalMin: 400, apertureWide: 2.8, filterMM: 40.5, oss: true, mfdMeters: 2.70, weightGrams: 2895, year: 2018, notes: "Uses 40.5mm drop-in rear filters"),
        lens(seed: "sel400f45gm", name: "Sony FE 400mm f/4.5 GM OSS", modelCode: "SEL400F45GM", series: "G Master",
             focalMin: 400, apertureWide: 4.5, filterMM: 95, oss: true, mfdMeters: 2.50, weightGrams: 994, year: 2026),
        lens(seed: "sel600f40gm", name: "Sony FE 600mm f/4 GM OSS", modelCode: "SEL600F40GM", series: "G Master",
             focalMin: 600, apertureWide: 4.0, filterMM: 40.5, oss: true, mfdMeters: 4.50, weightGrams: 3040, year: 2019, notes: "Uses 40.5mm drop-in rear filters"),
        lens(seed: "sel600f63gm", name: "Sony FE 600mm f/6.3 GM OSS", modelCode: "SEL600F63GM", series: "G Master",
             focalMin: 600, apertureWide: 6.3, filterMM: 95, oss: true, mfdMeters: 2.50, weightGrams: 995, year: 2026),
    ]

    // MARK: - 4. First-Party Sony FE Full-Frame Zooms & Teleconverters

    static let feZoomLensesAndTeleconverters: [GearCatalogEntry] = [
        lens(seed: "sel814g", name: "Sony FE 8-14mm f/3.5 Fisheye G", modelCode: "SEL814G", series: "G",
             focalMin: 8, focalMax: 14, apertureWide: 3.5, filterMM: nil, mfdMeters: 0.15, weightGrams: 314, year: 2026, notes: "Circular-to-diagonal full-frame fisheye zoom"),
        lens(seed: "sel1224gm", name: "Sony FE 12-24mm f/2.8 GM", modelCode: "SEL1224GM", series: "G Master",
             focalMin: 12, focalMax: 24, apertureWide: 2.8, filterMM: nil, mfdMeters: 0.28, weightGrams: 847, year: 2020, notes: "Rear sheet filter slot"),
        lens(seed: "sel1224g", name: "Sony FE 12-24mm f/4 G", modelCode: "SEL1224G", series: "G",
             focalMin: 12, focalMax: 24, apertureWide: 4.0, filterMM: nil, mfdMeters: 0.28, weightGrams: 565, year: 2017),
        lens(seed: "sel1625g", name: "Sony FE 16-25mm f/2.8 G", modelCode: "SEL1625G", series: "G",
             focalMin: 16, focalMax: 25, apertureWide: 2.8, filterMM: 67, mfdMeters: 0.18, weightGrams: 409, year: 2024),
        lens(seed: "sel1635gm2", name: "Sony FE 16-35mm f/2.8 GM II", modelCode: "SEL1635GM2", series: "G Master",
             focalMin: 16, focalMax: 35, apertureWide: 2.8, filterMM: 82, mfdMeters: 0.22, weightGrams: 547, year: 2023),
        lens(seed: "sel1635gm", name: "Sony FE 16-35mm f/2.8 GM", modelCode: "SEL1635GM", series: "G Master",
             focalMin: 16, focalMax: 35, apertureWide: 2.8, filterMM: 82, mfdMeters: 0.28, weightGrams: 680, year: 2017),
        lens(seed: "selp1635g", name: "Sony FE PZ 16-35mm f/4 G", modelCode: "SELP1635G", series: "G",
             focalMin: 16, focalMax: 35, apertureWide: 4.0, filterMM: 72, mfdMeters: 0.28, weightGrams: 353, year: 2022),
        lens(seed: "sel1635z", name: "Sony Vario-Tessar T* FE 16-35mm f/4 ZA OSS", modelCode: "SEL1635Z", series: "ZEISS",
             focalMin: 16, focalMax: 35, apertureWide: 4.0, filterMM: 72, oss: true, mfdMeters: 0.28, weightGrams: 518, year: 2014),
        lens(seed: "sel2070g", name: "Sony FE 20-70mm f/4 G", modelCode: "SEL2070G", series: "G",
             focalMin: 20, focalMax: 70, apertureWide: 4.0, filterMM: 72, mfdMeters: 0.30, weightGrams: 488, year: 2023),
        lens(seed: "sel2450g", name: "Sony FE 24-50mm f/2.8 G", modelCode: "SEL2450G", series: "G",
             focalMin: 24, focalMax: 50, apertureWide: 2.8, filterMM: 67, mfdMeters: 0.19, weightGrams: 440, year: 2024),
        lens(seed: "sel2470gm2", name: "Sony FE 24-70mm f/2.8 GM II", modelCode: "SEL2470GM2", series: "G Master",
             focalMin: 24, focalMax: 70, apertureWide: 2.8, filterMM: 82, mfdMeters: 0.21, weightGrams: 695, year: 2022),
        lens(seed: "sel2470gm", name: "Sony FE 24-70mm f/2.8 GM", modelCode: "SEL2470GM", series: "G Master",
             focalMin: 24, focalMax: 70, apertureWide: 2.8, filterMM: 82, mfdMeters: 0.38, weightGrams: 886, year: 2016),
        lens(seed: "sel2470z", name: "Sony Vario-Tessar T* FE 24-70mm f/4 ZA OSS", modelCode: "SEL2470Z", series: "ZEISS",
             focalMin: 24, focalMax: 70, apertureWide: 4.0, filterMM: 67, oss: true, mfdMeters: 0.40, weightGrams: 426, year: 2013),
        lens(seed: "sel24105g", name: "Sony FE 24-105mm f/4 G OSS", modelCode: "SEL24105G", series: "G",
             focalMin: 24, focalMax: 105, apertureWide: 4.0, filterMM: 77, oss: true, mfdMeters: 0.38, weightGrams: 663, year: 2017),
        lens(seed: "sel24240", name: "Sony FE 24-240mm f/3.5-6.3 OSS", modelCode: "SEL24240", series: "FE",
             focalMin: 24, focalMax: 240, apertureWide: 3.5, apertureTele: 6.3, filterMM: 72, oss: true, mfdMeters: 0.50, weightGrams: 780, year: 2015),
        lens(seed: "sel2860", name: "Sony FE 28-60mm f/4-5.6", modelCode: "SEL2860", series: "FE",
             focalMin: 28, focalMax: 60, apertureWide: 4.0, apertureTele: 5.6, filterMM: 40.5, mfdMeters: 0.30, weightGrams: 167, year: 2020),
        lens(seed: "sel2870gm", name: "Sony FE 28-70mm f/2 GM", modelCode: "SEL2870GM", series: "G Master",
             focalMin: 28, focalMax: 70, apertureWide: 2.0, filterMM: 86, mfdMeters: 0.38, weightGrams: 918, year: 2024),
        lens(seed: "sel28702", name: "Sony FE 28-70mm f/3.5-5.6 OSS II", modelCode: "SEL28702", series: "FE",
             focalMin: 28, focalMax: 70, apertureWide: 3.5, apertureTele: 5.6, filterMM: 55, oss: true, mfdMeters: 0.30, weightGrams: 293, year: 2026, notes: "Updated AF motor supporting 120 fps tracking"),
        lens(seed: "sel2870", name: "Sony FE 28-70mm f/3.5-5.6 OSS", modelCode: "SEL2870", series: "FE",
             focalMin: 28, focalMax: 70, apertureWide: 3.5, apertureTele: 5.6, filterMM: 55, oss: true, mfdMeters: 0.30, weightGrams: 295, year: 2013),
        lens(seed: "selp28135g", name: "Sony FE PZ 28-135mm f/4 G OSS", modelCode: "SELP28135G", series: "G",
             focalMin: 28, focalMax: 135, apertureWide: 4.0, filterMM: 95, oss: true, mfdMeters: 0.40, weightGrams: 1215, year: 2014),
        lens(seed: "sel50150gm", name: "Sony FE 50-150mm f/2 GM", modelCode: "SEL50150GM", series: "G Master",
             focalMin: 50, focalMax: 150, apertureWide: 2.0, filterMM: 95, mfdMeters: 0.40, weightGrams: 1340, year: 2025, notes: "Internal zoom constant f/2 telephoto"),
        lens(seed: "sel70200gm2", name: "Sony FE 70-200mm f/2.8 GM OSS II", modelCode: "SEL70200GM2", series: "G Master",
             focalMin: 70, focalMax: 200, apertureWide: 2.8, filterMM: 77, oss: true, mfdMeters: 0.40, weightGrams: 1045, year: 2021),
        lens(seed: "sel70200gm", name: "Sony FE 70-200mm f/2.8 GM OSS", modelCode: "SEL70200GM", series: "G Master",
             focalMin: 70, focalMax: 200, apertureWide: 2.8, filterMM: 77, oss: true, mfdMeters: 0.96, weightGrams: 1480, year: 2016),
        lens(seed: "sel70200g2", name: "Sony FE 70-200mm f/4 Macro G OSS II", modelCode: "SEL70200G2", series: "G",
             focalMin: 70, focalMax: 200, apertureWide: 4.0, filterMM: 72, oss: true, mfdMeters: 0.26, weightGrams: 794, year: 2023),
        lens(seed: "sel70200g", name: "Sony FE 70-200mm f/4 G OSS", modelCode: "SEL70200G", series: "G",
             focalMin: 70, focalMax: 200, apertureWide: 4.0, filterMM: 72, oss: true, mfdMeters: 1.00, weightGrams: 840, year: 2014),
        lens(seed: "sel70300g", name: "Sony FE 70-300mm f/4.5-5.6 G OSS", modelCode: "SEL70300G", series: "G",
             focalMin: 70, focalMax: 300, apertureWide: 4.5, apertureTele: 5.6, filterMM: 72, oss: true, mfdMeters: 0.90, weightGrams: 854, year: 2016),
        lens(seed: "sel100400mc", name: "Sony FE 100-400mm f/4.5 GM OSS", modelCode: "SEL100400MC", series: "G Master",
             focalMin: 100, focalMax: 400, apertureWide: 4.5, filterMM: 95, oss: true, mfdMeters: 0.64, weightGrams: 1840, year: 2026, notes: "Constant f/4.5 internal zoom, 40.5mm drop-in filter support"),
        lens(seed: "sel100400gm", name: "Sony FE 100-400mm f/4.5-5.6 GM OSS", modelCode: "SEL100400GM", series: "G Master",
             focalMin: 100, focalMax: 400, apertureWide: 4.5, apertureTele: 5.6, filterMM: 77, oss: true, mfdMeters: 0.98, weightGrams: 1395, year: 2017),
        lens(seed: "sel100400", name: "Sony FE 100-400mm f/5.6-8 OSS", modelCode: "SEL100400", series: "FE",
             focalMin: 100, focalMax: 400, apertureWide: 5.6, apertureTele: 8.0, filterMM: 67, oss: true, mfdMeters: 0.85, weightGrams: 654, year: 2026, notes: "Compact travel super-telephoto zoom with TC support"),
        lens(seed: "sel200600g", name: "Sony FE 200-600mm f/5.6-6.3 G OSS", modelCode: "SEL200600G", series: "G",
             focalMin: 200, focalMax: 600, apertureWide: 5.6, apertureTele: 6.3, filterMM: 95, oss: true, mfdMeters: 2.40, weightGrams: 2115, year: 2019),
        lens(seed: "sel400800g", name: "Sony FE 400-800mm f/6.3-8 G OSS", modelCode: "SEL400800G", series: "G",
             focalMin: 400, focalMax: 800, apertureWide: 6.3, apertureTele: 8.0, filterMM: 105, oss: true, mfdMeters: 1.70, weightGrams: 2475, year: 2025, notes: "Internal zoom super-telephoto"),

        // Teleconverters (Mount Adapters / Accessories or Optics)
        GearCatalogEntry(
            id: deterministicUUID(seed: "sony.lens.sel14tc"),
            brand: "Sony",
            name: "Sony FE 1.4x Teleconverter",
            modelCode: "SEL14TC",
            series: "Teleconverter",
            category: .accessories,
            defaultQuantity: 1,
            weightGrams: 167,
            notes: "Multiplies focal length by 1.4× (-1 stop light loss) on compatible FE telephotos",
            specs: GearSpecs(
                mountSystem: "Sony E",
                sensorFormat: "Full-Frame",
                customSpecs: [GearCustomSpec(label: "Magnification", value: "1.4×")]
            ),
            isBuiltIn: true
        ),
        GearCatalogEntry(
            id: deterministicUUID(seed: "sony.lens.sel20tc"),
            brand: "Sony",
            name: "Sony FE 2.0x Teleconverter",
            modelCode: "SEL20TC",
            series: "Teleconverter",
            category: .accessories,
            defaultQuantity: 1,
            weightGrams: 207,
            notes: "Multiplies focal length by 2.0× (-2 stops light loss) on compatible FE telephotos",
            specs: GearSpecs(
                mountSystem: "Sony E",
                sensorFormat: "Full-Frame",
                customSpecs: [GearCustomSpec(label: "Magnification", value: "2.0×")]
            ),
            isBuiltIn: true
        ),
    ]

    // MARK: - 5. First-Party Sony APS-C E-Mount Lenses

    static let apscLenses: [GearCatalogEntry] = [
        lens(seed: "sel11f18", name: "Sony E 11mm f/1.8", modelCode: "SEL11F18", series: "APS-C E",
             focalMin: 11, apertureWide: 1.8, sensor: "APS-C", filterMM: 55, mfdMeters: 0.12, weightGrams: 181, year: 2022),
        lens(seed: "sel15f14g", name: "Sony E 15mm f/1.4 G", modelCode: "SEL15F14G", series: "APS-C G",
             focalMin: 15, apertureWide: 1.4, sensor: "APS-C", filterMM: 55, mfdMeters: 0.17, weightGrams: 219, year: 2022),
        lens(seed: "sel16f28", name: "Sony E 16mm f/2.8", modelCode: "SEL16F28", series: "APS-C E",
             focalMin: 16, apertureWide: 2.8, sensor: "APS-C", filterMM: 49, mfdMeters: 0.24, weightGrams: 67, year: 2010),
        lens(seed: "sel20f28", name: "Sony E 20mm f/2.8", modelCode: "SEL20F28", series: "APS-C E",
             focalMin: 20, apertureWide: 2.8, sensor: "APS-C", filterMM: 49, mfdMeters: 0.20, weightGrams: 69, year: 2013),
        lens(seed: "sel24f18z", name: "Sony Sonnar T* E 24mm f/1.8 ZA", modelCode: "SEL24F18Z", series: "APS-C ZEISS",
             focalMin: 24, apertureWide: 1.8, sensor: "APS-C", filterMM: 49, mfdMeters: 0.16, weightGrams: 225, year: 2011),
        lens(seed: "sel30m35", name: "Sony E 30mm f/3.5 Macro", modelCode: "SEL30M35", series: "APS-C E",
             focalMin: 30, apertureWide: 3.5, sensor: "APS-C", filterMM: 49, mfdMeters: 0.095, weightGrams: 138, year: 2011),
        lens(seed: "sel35f18", name: "Sony E 35mm f/1.8 OSS", modelCode: "SEL35F18", series: "APS-C E",
             focalMin: 35, apertureWide: 1.8, sensor: "APS-C", filterMM: 49, oss: true, mfdMeters: 0.30, weightGrams: 154, year: 2012),
        lens(seed: "sel50f18", name: "Sony E 50mm f/1.8 OSS", modelCode: "SEL50F18", series: "APS-C E",
             focalMin: 50, apertureWide: 1.8, sensor: "APS-C", filterMM: 49, oss: true, mfdMeters: 0.39, weightGrams: 202, year: 2011),
        lens(seed: "selp1020g", name: "Sony E PZ 10-20mm f/4 G", modelCode: "SELP1020G", series: "APS-C G",
             focalMin: 10, focalMax: 20, apertureWide: 4.0, sensor: "APS-C", filterMM: 62, mfdMeters: 0.13, weightGrams: 178, year: 2022),
        lens(seed: "sel1018", name: "Sony E 10-18mm f/4 OSS", modelCode: "SEL1018", series: "APS-C E",
             focalMin: 10, focalMax: 18, apertureWide: 4.0, sensor: "APS-C", filterMM: 62, oss: true, mfdMeters: 0.25, weightGrams: 225, year: 2012),
        lens(seed: "selp16502", name: "Sony E PZ 16-50mm f/3.5-5.6 OSS II", modelCode: "SELP16502", series: "APS-C E",
             focalMin: 16, focalMax: 50, apertureWide: 3.5, apertureTele: 5.6, sensor: "APS-C", filterMM: 40.5, oss: true, mfdMeters: 0.25, weightGrams: 107, year: 2024),
        lens(seed: "selp1650", name: "Sony E PZ 16-50mm f/3.5-5.6 OSS", modelCode: "SELP1650", series: "APS-C E",
             focalMin: 16, focalMax: 50, apertureWide: 3.5, apertureTele: 5.6, sensor: "APS-C", filterMM: 40.5, oss: true, mfdMeters: 0.25, weightGrams: 116, year: 2013),
        lens(seed: "sel1655g", name: "Sony E 16-55mm f/2.8 G", modelCode: "SEL1655G", series: "APS-C G",
             focalMin: 16, focalMax: 55, apertureWide: 2.8, sensor: "APS-C", filterMM: 67, mfdMeters: 0.33, weightGrams: 494, year: 2019),
        lens(seed: "sel1670z", name: "Sony Vario-Tessar T* E 16-70mm f/4 ZA OSS", modelCode: "SEL1670Z", series: "APS-C ZEISS",
             focalMin: 16, focalMax: 70, apertureWide: 4.0, sensor: "APS-C", filterMM: 55, oss: true, mfdMeters: 0.35, weightGrams: 308, year: 2013),
        lens(seed: "selp18105g", name: "Sony E PZ 18-105mm f/4 G OSS", modelCode: "SELP18105G", series: "APS-C G",
             focalMin: 18, focalMax: 105, apertureWide: 4.0, sensor: "APS-C", filterMM: 72, oss: true, mfdMeters: 0.45, weightGrams: 427, year: 2013),
        lens(seed: "selp18110g", name: "Sony E PZ 18-110mm f/4 G OSS", modelCode: "SELP18110G", series: "APS-C G",
             focalMin: 18, focalMax: 110, apertureWide: 4.0, sensor: "APS-C", filterMM: 95, oss: true, mfdMeters: 0.40, weightGrams: 1105, year: 2016),
        lens(seed: "sel18135", name: "Sony E 18-135mm f/3.5-5.6 OSS", modelCode: "SEL18135", series: "APS-C E",
             focalMin: 18, focalMax: 135, apertureWide: 3.5, apertureTele: 5.6, sensor: "APS-C", filterMM: 55, oss: true, mfdMeters: 0.45, weightGrams: 325, year: 2018),
        lens(seed: "sel18200le", name: "Sony E 18-200mm f/3.5-6.3 OSS LE", modelCode: "SEL18200LE", series: "APS-C E",
             focalMin: 18, focalMax: 200, apertureWide: 3.5, apertureTele: 6.3, sensor: "APS-C", filterMM: 62, oss: true, mfdMeters: 0.50, weightGrams: 460, year: 2012),
        lens(seed: "sel18200", name: "Sony E 18-200mm f/3.5-6.3 OSS", modelCode: "SEL18200", series: "APS-C E",
             focalMin: 18, focalMax: 200, apertureWide: 3.5, apertureTele: 6.3, sensor: "APS-C", filterMM: 67, oss: true, mfdMeters: 0.30, weightGrams: 524, year: 2010),
        lens(seed: "selp18200", name: "Sony E PZ 18-200mm f/3.5-6.3 OSS", modelCode: "SELP18200", series: "APS-C E",
             focalMin: 18, focalMax: 200, apertureWide: 3.5, apertureTele: 6.3, sensor: "APS-C", filterMM: 67, oss: true, mfdMeters: 0.30, weightGrams: 649, year: 2012),
        lens(seed: "sel55210", name: "Sony E 55-210mm f/4.5-6.3 OSS", modelCode: "SEL55210", series: "APS-C E",
             focalMin: 55, focalMax: 210, apertureWide: 4.5, apertureTele: 6.3, sensor: "APS-C", filterMM: 49, oss: true, mfdMeters: 1.00, weightGrams: 345, year: 2011),
        lens(seed: "sel70350g", name: "Sony E 70-350mm f/4.5-6.3 G OSS", modelCode: "SEL70350G", series: "APS-C G",
             focalMin: 70, focalMax: 350, apertureWide: 4.5, apertureTele: 6.3, sensor: "APS-C", filterMM: 67, oss: true, mfdMeters: 1.10, weightGrams: 625, year: 2019),
    ]

    // MARK: - 6. First-Party Sony Batteries & Chargers

    static let batteriesAndPower: [GearCatalogEntry] = [
        battery(seed: "np-sa100", name: "Sony NP-SA100 SA-Series Battery", modelCode: "NP-SA100",
                mAh: 2670, wh: 20.9, voltage: 7.82, weightGrams: 89,
                notes: "High-capacity InfoLITHIUM pack for α7R VI and FX5"),
        battery(seed: "np-fz100", name: "Sony NP-FZ100 Z-Series Battery", modelCode: "NP-FZ100",
                mAh: 2280, wh: 16.4, voltage: 7.2, weightGrams: 83,
                notes: "Standard Z-series InfoLITHIUM pack for α1 II, α7 V, α7R III–V, α9, α6700, FX3"),
        battery(seed: "np-fw50", name: "Sony NP-FW50 W-Series Battery", modelCode: "NP-FW50",
                mAh: 1020, wh: 7.3, voltage: 7.2, weightGrams: 42,
                notes: "W-series InfoLITHIUM pack for α7/α7 II, α7R/II, α7S/II, α5000–α6500"),
        battery(seed: "np-bx1", name: "Sony NP-BX1 X-Series Battery", modelCode: "NP-BX1",
                mAh: 1240, wh: 4.5, voltage: 3.6, weightGrams: 25,
                notes: "X-series pack for RX100 / ZV-1 / RX1R III"),

        charger(seed: "bc-sad1", name: "Sony BC-SAD1 Dual SA Charger", modelCode: "BC-SAD1",
                batteryFit: "NP-SA100", watts: 45, weightGrams: 130,
                notes: "USB-C PD dual-bay rapid charger (~115 min for 2× NP-SA100)"),
        charger(seed: "bc-zd1", name: "Sony BC-ZD1 Dual Z Charger", modelCode: "BC-ZD1",
                batteryFit: "NP-FZ100", watts: 30, weightGrams: 149,
                notes: "USB-C PD dual-bay simultaneous charger (~155 min for 2× NP-FZ100)"),
        charger(seed: "bc-qz1", name: "Sony BC-QZ1 Quick Z Charger", modelCode: "BC-QZ1",
                batteryFit: "NP-FZ100", watts: 18, weightGrams: 125,
                notes: "Single-bay AC mains charger (~150 min for 1× NP-FZ100)"),
        charger(seed: "bc-trw", name: "Sony BC-TRW W-Series Charger", modelCode: "BC-TRW",
                batteryFit: "NP-FW50", watts: 10, weightGrams: 70,
                notes: "Compact AC wall charger for NP-FW50"),
    ]

    // MARK: - 7. First-Party Sony Memory Cards & Card Readers

    static let memoryCardsAndReaders: [GearCatalogEntry] = [
        // CFexpress 4.0 Type A (CEA-G TOUGH Gen 2)
        card(seed: "cea-g1920t", name: "Sony CFexpress Type A 1920GB (CEA-G1920T)", modelCode: "CEA-G1920T",
             series: "CFexpress A", cardType: "CFexpress Type A", capacityGB: 1920, readMBs: 1800, writeMBs: 1700,
             speedClass: "CFexpress 4.0 · VPG400", weightGrams: 5, notes: "TOUGH IP57, min 400 MB/s sustained"),
        card(seed: "cea-g960t", name: "Sony CFexpress Type A 960GB (CEA-G960T)", modelCode: "CEA-G960T",
             series: "CFexpress A", cardType: "CFexpress Type A", capacityGB: 960, readMBs: 1800, writeMBs: 1700,
             speedClass: "CFexpress 4.0 · VPG400", weightGrams: 5, notes: "TOUGH IP57, min 400 MB/s sustained"),
        card(seed: "cea-g480t", name: "Sony CFexpress Type A 480GB (CEA-G480T)", modelCode: "CEA-G480T",
             series: "CFexpress A", cardType: "CFexpress Type A", capacityGB: 480, readMBs: 1800, writeMBs: 1700,
             speedClass: "CFexpress 4.0 · VPG400", weightGrams: 5, notes: "TOUGH IP57, min 400 MB/s sustained"),
        card(seed: "cea-g240t", name: "Sony CFexpress Type A 240GB (CEA-G240T)", modelCode: "CEA-G240T",
             series: "CFexpress A", cardType: "CFexpress Type A", capacityGB: 240, readMBs: 1800, writeMBs: 1700,
             speedClass: "CFexpress 4.0 · VPG400", weightGrams: 5, notes: "TOUGH IP57, min 400 MB/s sustained"),

        // CFexpress 2.0 Type A (CEA-G TOUGH Gen 1)
        card(seed: "cea-g640t", name: "Sony CFexpress Type A 640GB (CEA-G640T)", modelCode: "CEA-G640T",
             series: "CFexpress A", cardType: "CFexpress Type A", capacityGB: 640, readMBs: 800, writeMBs: 700,
             speedClass: "CFexpress 2.0 · VPG400", weightGrams: 5, notes: "TOUGH IP57"),
        card(seed: "cea-g320t", name: "Sony CFexpress Type A 320GB (CEA-G320T)", modelCode: "CEA-G320T",
             series: "CFexpress A", cardType: "CFexpress Type A", capacityGB: 320, readMBs: 800, writeMBs: 700,
             speedClass: "CFexpress 2.0 · VPG400", weightGrams: 5, notes: "TOUGH IP57"),
        card(seed: "cea-g160t", name: "Sony CFexpress Type A 160GB (CEA-G160T)", modelCode: "CEA-G160T",
             series: "CFexpress A", cardType: "CFexpress Type A", capacityGB: 160, readMBs: 800, writeMBs: 700,
             speedClass: "CFexpress 2.0 · VPG400", weightGrams: 5, notes: "TOUGH IP57"),
        card(seed: "cea-g80t", name: "Sony CFexpress Type A 80GB (CEA-G80T)", modelCode: "CEA-G80T",
             series: "CFexpress A", cardType: "CFexpress Type A", capacityGB: 80, readMBs: 800, writeMBs: 700,
             speedClass: "CFexpress 2.0 · VPG400", weightGrams: 5, notes: "TOUGH IP57"),

        // CFexpress Type A CEA-M Series
        card(seed: "cea-m1920t", name: "Sony CFexpress Type A 1920GB (CEA-M1920T)", modelCode: "CEA-M1920T",
             series: "CFexpress A", cardType: "CFexpress Type A", capacityGB: 1920, readMBs: 800, writeMBs: 700,
             speedClass: "CFexpress 2.0 · VPG200", weightGrams: 5, notes: "High-capacity TOUGH VPG200"),
        card(seed: "cea-m960t", name: "Sony CFexpress Type A 960GB (CEA-M960T)", modelCode: "CEA-M960T",
             series: "CFexpress A", cardType: "CFexpress Type A", capacityGB: 960, readMBs: 800, writeMBs: 700,
             speedClass: "CFexpress 2.0 · VPG200", weightGrams: 5, notes: "High-capacity TOUGH VPG200"),

        // Sony SF-G TOUGH UHS-II V90 SD Cards
        card(seed: "sf-g128t", name: "Sony SF-G TOUGH 128GB SDXC (SF-G128T)", modelCode: "SF-G128T",
             series: "SD UHS-II", cardType: "SDXC UHS-II", capacityGB: 128, readMBs: 300, writeMBs: 299,
             speedClass: "UHS-II V90", weightGrams: 2, notes: "Ribless IP68 TOUGH SDXC"),
        card(seed: "sf-g64t", name: "Sony SF-G TOUGH 64GB SDXC (SF-G64T)", modelCode: "SF-G64T",
             series: "SD UHS-II", cardType: "SDXC UHS-II", capacityGB: 64, readMBs: 300, writeMBs: 299,
             speedClass: "UHS-II V90", weightGrams: 2, notes: "Ribless IP68 TOUGH SDXC"),
        card(seed: "sf-g32t", name: "Sony SF-G TOUGH 32GB SDHC (SF-G32T)", modelCode: "SF-G32T",
             series: "SD UHS-II", cardType: "SDHC UHS-II", capacityGB: 32, readMBs: 300, writeMBs: 299,
             speedClass: "UHS-II V90", weightGrams: 2, notes: "Ribless IP68 TOUGH SDHC"),

        // Sony SF-M TOUGH UHS-II V60 SD Cards
        card(seed: "sf-m512t", name: "Sony SF-M TOUGH 512GB SDXC (SF-M512T)", modelCode: "SF-M512T",
             series: "SD UHS-II", cardType: "SDXC UHS-II", capacityGB: 512, readMBs: 277, writeMBs: 150,
             speedClass: "UHS-II V60", weightGrams: 2, notes: "Ribless IP68 TOUGH SDXC"),
        card(seed: "sf-m256t", name: "Sony SF-M TOUGH 256GB SDXC (SF-M256T)", modelCode: "SF-M256T",
             series: "SD UHS-II", cardType: "SDXC UHS-II", capacityGB: 256, readMBs: 277, writeMBs: 150,
             speedClass: "UHS-II V60", weightGrams: 2, notes: "Ribless IP68 TOUGH SDXC"),
        card(seed: "sf-m128t", name: "Sony SF-M TOUGH 128GB SDXC (SF-M128T)", modelCode: "SF-M128T",
             series: "SD UHS-II", cardType: "SDXC UHS-II", capacityGB: 128, readMBs: 277, writeMBs: 150,
             speedClass: "UHS-II V60", weightGrams: 2, notes: "Ribless IP68 TOUGH SDXC"),
        card(seed: "sf-m64t", name: "Sony SF-M TOUGH 64GB SDXC (SF-M64T)", modelCode: "SF-M64T",
             series: "SD UHS-II", cardType: "SDXC UHS-II", capacityGB: 64, readMBs: 277, writeMBs: 150,
             speedClass: "UHS-II V60", weightGrams: 2, notes: "Ribless IP68 TOUGH SDXC"),

        // Sony SF-E UHS-II V60 SD Cards
        card(seed: "sf-e256", name: "Sony SF-E Series 256GB SDXC (SF-E256)", modelCode: "SF-E256",
             series: "SD UHS-II", cardType: "SDXC UHS-II", capacityGB: 256, readMBs: 270, writeMBs: 120,
             speedClass: "UHS-II V60", weightGrams: 2),
        card(seed: "sf-e128", name: "Sony SF-E Series 128GB SDXC (SF-E128)", modelCode: "SF-E128",
             series: "SD UHS-II", cardType: "SDXC UHS-II", capacityGB: 128, readMBs: 270, writeMBs: 120,
             speedClass: "UHS-II V60", weightGrams: 2),
        card(seed: "sf-e64", name: "Sony SF-E Series 64GB SDXC (SF-E64)", modelCode: "SF-E64",
             series: "SD UHS-II", cardType: "SDXC UHS-II", capacityGB: 64, readMBs: 270, writeMBs: 100,
             speedClass: "UHS-II V60", weightGrams: 2),

        // Sony First-Party Card Readers
        reader(seed: "mrw-g3", name: "Sony MRW-G3 CFexpress 4.0 Type A Reader", modelCode: "MRW-G3",
               interfaceType: "USB4 / USB-C 40Gbps", weightGrams: 106,
               notes: "Supports CFexpress 4.0 Type A full-speed offload"),
        reader(seed: "mrw-g2", name: "Sony MRW-G2 CFexpress A / SD Card Reader", modelCode: "MRW-G2",
               interfaceType: "USB 3.2 Gen 2 (10Gbps) USB-C", weightGrams: 95,
               notes: "Dual slot for CFexpress Type A and UHS-II/I SD"),
    ]
}
