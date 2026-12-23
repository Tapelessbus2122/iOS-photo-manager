import Foundation

enum ProFieldGearDatabase {
    static let allEntries: [GearCatalogEntry] = (
        nextorageDelkinOWCCards
        + proAudioAndMonitoring
        + lightModifiersAndStands
        + cablesDocksAndRouters
        + proSupportAndHeads
        + telephotoCoversAndBags
        + tracksideEssentials
        + proPowerAndChargers
    )

    // MARK: - Compact Typed Builders

    private static func customSpec(
        group: String,
        seed: String,
        key: String,
        label: String,
        value: String
    ) -> GearCustomSpec {
        GearCustomSpec(
            id: SonyGearDatabase.deterministicUUID(seed: "pro.\(group).\(seed).\(key)"),
            label: label,
            value: value
        )
    }

    private static func memoryCard(
        seed: String,
        brand: String,
        name: String,
        modelCode: String,
        series: String,
        cardType: String,
        capacityGB: Int,
        readMBs: Int,
        writeMBs: Int,
        speedClass: String,
        weightGrams: Int,
        year: Int,
        notes: String = ""
    ) -> GearCatalogEntry {
        GearCatalogEntry(
            id: SonyGearDatabase.deterministicUUID(seed: "pro.card.\(seed)"),
            brand: brand,
            name: name,
            modelCode: modelCode,
            series: series,
            category: .memoryCards,
            defaultQuantity: 1,
            weightGrams: weightGrams,
            notes: notes,
            specs: GearSpecs(
                releaseYear: year,
                cardType: cardType,
                capacityGB: capacityGB,
                readSpeedMBs: readMBs,
                writeSpeedMBs: writeMBs,
                speedClass: speedClass
            ),
            isBuiltIn: true
        )
    }

    private static func audioItem(
        seed: String,
        brand: String,
        name: String,
        modelCode: String,
        series: String,
        polarPattern: String = "",
        interfaceType: String,
        batteryType: String = "",
        weightGrams: Int,
        year: Int,
        extra: [(key: String, label: String, value: String)] = [],
        notes: String = ""
    ) -> GearCatalogEntry {
        GearCatalogEntry(
            id: SonyGearDatabase.deterministicUUID(seed: "pro.audio.\(seed)"),
            brand: brand,
            name: name,
            modelCode: modelCode,
            series: series,
            category: .audio,
            defaultQuantity: 1,
            weightGrams: weightGrams,
            notes: notes,
            specs: GearSpecs(
                releaseYear: year,
                interfaceType: interfaceType,
                batteryType: batteryType,
                polarPattern: polarPattern,
                customSpecs: extra.map {
                    customSpec(group: "audio", seed: seed, key: $0.key, label: $0.label, value: $0.value)
                }
            ),
            isBuiltIn: true
        )
    }

    private static func lightingAccessory(
        seed: String,
        brand: String,
        name: String,
        modelCode: String,
        series: String,
        interfaceType: String,
        material: String = "",
        weightGrams: Int,
        year: Int,
        extra: [(key: String, label: String, value: String)] = [],
        notes: String = ""
    ) -> GearCatalogEntry {
        GearCatalogEntry(
            id: SonyGearDatabase.deterministicUUID(seed: "pro.lighting.\(seed)"),
            brand: brand,
            name: name,
            modelCode: modelCode,
            series: series,
            category: .lighting,
            defaultQuantity: 1,
            weightGrams: weightGrams,
            notes: notes,
            specs: GearSpecs(
                releaseYear: year,
                interfaceType: interfaceType,
                material: material,
                customSpecs: extra.map {
                    customSpec(group: "lighting", seed: seed, key: $0.key, label: $0.label, value: $0.value)
                }
            ),
            isBuiltIn: true
        )
    }

    private static func accessory(
        seed: String,
        brand: String,
        name: String,
        modelCode: String,
        series: String,
        interfaceType: String = "",
        material: String = "",
        weightGrams: Int,
        year: Int,
        extra: [(key: String, label: String, value: String)] = [],
        notes: String = ""
    ) -> GearCatalogEntry {
        GearCatalogEntry(
            id: SonyGearDatabase.deterministicUUID(seed: "pro.acc.\(seed)"),
            brand: brand,
            name: name,
            modelCode: modelCode,
            series: series,
            category: .accessories,
            defaultQuantity: 1,
            weightGrams: weightGrams,
            notes: notes,
            specs: GearSpecs(
                releaseYear: year,
                interfaceType: interfaceType,
                material: material,
                customSpecs: extra.map {
                    customSpec(group: "acc", seed: seed, key: $0.key, label: $0.label, value: $0.value)
                }
            ),
            isBuiltIn: true
        )
    }

    private static func supportItem(
        seed: String,
        brand: String,
        name: String,
        modelCode: String,
        series: String,
        material: String,
        maxLoadKg: Double,
        maxHeightCm: Double? = nil,
        foldedLengthCm: Double? = nil,
        weightGrams: Int,
        year: Int,
        notes: String = ""
    ) -> GearCatalogEntry {
        GearCatalogEntry(
            id: SonyGearDatabase.deterministicUUID(seed: "pro.support.\(seed)"),
            brand: brand,
            name: name,
            modelCode: modelCode,
            series: series,
            category: .support,
            defaultQuantity: 1,
            weightGrams: weightGrams,
            notes: notes,
            specs: GearSpecs(
                releaseYear: year,
                maxLoadKg: maxLoadKg,
                maxHeightCm: maxHeightCm,
                foldedLengthCm: foldedLengthCm,
                material: material
            ),
            isBuiltIn: true
        )
    }

    private static func weatherItem(
        seed: String,
        brand: String,
        name: String,
        modelCode: String,
        series: String,
        interfaceType: String,
        material: String,
        weightGrams: Int,
        year: Int,
        custom: [(key: String, label: String, value: String)],
        notes: String = ""
    ) -> GearCatalogEntry {
        GearCatalogEntry(
            id: SonyGearDatabase.deterministicUUID(seed: "pro.weather.\(seed)"),
            brand: brand,
            name: name,
            modelCode: modelCode,
            series: series,
            category: .weather,
            defaultQuantity: 1,
            weightGrams: weightGrams,
            notes: notes,
            specs: GearSpecs(
                releaseYear: year,
                interfaceType: interfaceType,
                material: material,
                customSpecs: custom.map {
                    customSpec(group: "weather", seed: seed, key: $0.key, label: $0.label, value: $0.value)
                }
            ),
            isBuiltIn: true
        )
    }

    private static func charger(
        seed: String,
        brand: String,
        name: String,
        modelCode: String,
        series: String,
        powerKind: GearPowerKind,
        batteryType: String,
        watts: Int,
        interfaceType: String,
        weightGrams: Int,
        year: Int,
        notes: String = ""
    ) -> GearCatalogEntry {
        GearCatalogEntry(
            id: SonyGearDatabase.deterministicUUID(seed: "pro.charger.\(seed)"),
            brand: brand,
            name: name,
            modelCode: modelCode,
            series: series,
            category: .chargers,
            defaultQuantity: 1,
            weightGrams: weightGrams,
            notes: notes,
            specs: GearSpecs(
                releaseYear: year,
                interfaceType: interfaceType,
                powerKind: powerKind,
                batteryType: batteryType,
                maxOutputWatts: watts
            ),
            isBuiltIn: true
        )
    }

    private static func powerPack(
        seed: String,
        brand: String,
        name: String,
        modelCode: String,
        series: String,
        batteryType: String,
        mAh: Int,
        wh: Double,
        voltage: Double?,
        watts: Int,
        weightGrams: Int,
        year: Int,
        notes: String = ""
    ) -> GearCatalogEntry {
        GearCatalogEntry(
            id: SonyGearDatabase.deterministicUUID(seed: "pro.power.\(seed)"),
            brand: brand,
            name: name,
            modelCode: modelCode,
            series: series,
            category: .power,
            defaultQuantity: 1,
            weightGrams: weightGrams,
            notes: notes,
            specs: GearSpecs(
                releaseYear: year,
                powerKind: .powerBank,
                batteryType: batteryType,
                capacityMAh: mAh,
                energyCapacityWh: wh,
                voltageV: voltage,
                maxOutputWatts: watts
            ),
            isBuiltIn: true
        )
    }

    // MARK: - 1. Nextorage, Delkin Devices & OWC Atlas Pro Memory Cards (19)

    static let nextorageDelkinOWCCards: [GearCatalogEntry] = [
        // Nextorage CFexpress Type A (8)
        memoryCard(seed: "nx-a1pro-160", brand: "Nextorage", name: "Nextorage NX-A1PRO 160GB CFexpress Type A",
                   modelCode: "NX-A1PRO160G", series: "CFexpress A", cardType: "CFexpress Type A",
                   capacityGB: 160, readMBs: 950, writeMBs: 950, speedClass: "CFexpress 2.0 · VPG400",
                   weightGrams: 3, year: 2023, notes: "Ex-Sony memory engineering team; VPG400 sustained"),
        memoryCard(seed: "nx-a1pro-320", brand: "Nextorage", name: "Nextorage NX-A1PRO 320GB CFexpress Type A",
                   modelCode: "NX-A1PRO320G", series: "CFexpress A", cardType: "CFexpress Type A",
                   capacityGB: 320, readMBs: 950, writeMBs: 950, speedClass: "CFexpress 2.0 · VPG400",
                   weightGrams: 3, year: 2023, notes: "Ideal for Sony α1 / α9 III high-speed bursts"),
        memoryCard(seed: "nx-a1pro-640", brand: "Nextorage", name: "Nextorage NX-A1PRO 640GB CFexpress Type A",
                   modelCode: "NX-A1PRO640G", series: "CFexpress A", cardType: "CFexpress Type A",
                   capacityGB: 640, readMBs: 950, writeMBs: 950, speedClass: "CFexpress 2.0 · VPG400",
                   weightGrams: 3, year: 2023, notes: "High-capacity VPG400 card for long race sessions"),
        memoryCard(seed: "nx-a2pro-160", brand: "Nextorage", name: "Nextorage NX-A2PRO 160GB CFexpress 4.0 Type A",
                   modelCode: "NX-A2PRO160G", series: "CFexpress A", cardType: "CFexpress Type A",
                   capacityGB: 160, readMBs: 1950, writeMBs: 1900, speedClass: "CFexpress 4.0 · VPG400",
                   weightGrams: 3, year: 2024, notes: "PCIe 4.0 Type A for rapid USB4 offload"),
        memoryCard(seed: "nx-a2pro-320", brand: "Nextorage", name: "Nextorage NX-A2PRO 320GB CFexpress 4.0 Type A",
                   modelCode: "NX-A2PRO320G", series: "CFexpress A", cardType: "CFexpress Type A",
                   capacityGB: 320, readMBs: 1950, writeMBs: 1900, speedClass: "CFexpress 4.0 · VPG400",
                   weightGrams: 3, year: 2024, notes: "Flagship CFexpress 4.0 Type A performance"),
        memoryCard(seed: "nx-a2pro-640", brand: "Nextorage", name: "Nextorage NX-A2PRO 640GB CFexpress 4.0 Type A",
                   modelCode: "NX-A2PRO640G", series: "CFexpress A", cardType: "CFexpress Type A",
                   capacityGB: 640, readMBs: 1950, writeMBs: 1900, speedClass: "CFexpress 4.0 · VPG400",
                   weightGrams: 3, year: 2024, notes: "Sustained 8K and 120fps RAW burst ready"),
        memoryCard(seed: "nx-a1se-160", brand: "Nextorage", name: "Nextorage NX-A1SE 160GB CFexpress Type A",
                   modelCode: "NX-A1SE160G", series: "CFexpress A", cardType: "CFexpress Type A",
                   capacityGB: 160, readMBs: 950, writeMBs: 950, speedClass: "CFexpress 2.0 · VPG200",
                   weightGrams: 3, year: 2023, notes: "Value VPG200 Type A card"),
        memoryCard(seed: "nx-a1se-320", brand: "Nextorage", name: "Nextorage NX-A1SE 320GB CFexpress Type A",
                   modelCode: "NX-A1SE320G", series: "CFexpress A", cardType: "CFexpress Type A",
                   capacityGB: 320, readMBs: 950, writeMBs: 950, speedClass: "CFexpress 2.0 · VPG200",
                   weightGrams: 3, year: 2023, notes: "High-capacity value Type A card"),
        // Nextorage CFexpress B & SD UHS-II (4)
        memoryCard(seed: "nx-b2pro-330", brand: "Nextorage", name: "Nextorage NX-B2PRO 330GB CFexpress 4.0 Type B",
                   modelCode: "NX-B2PRO330G", series: "CFexpress B", cardType: "CFexpress Type B",
                   capacityGB: 330, readMBs: 3900, writeMBs: 3600, speedClass: "CFexpress 4.0 · VPG400",
                   weightGrams: 10, year: 2024, notes: "Dynamic Auto Power Save thermal efficiency"),
        memoryCard(seed: "nx-b2pro-660", brand: "Nextorage", name: "Nextorage NX-B2PRO 660GB CFexpress 4.0 Type B",
                   modelCode: "NX-B2PRO660G", series: "CFexpress B", cardType: "CFexpress Type B",
                   capacityGB: 660, readMBs: 3900, writeMBs: 3600, speedClass: "CFexpress 4.0 · VPG400",
                   weightGrams: 10, year: 2024, notes: "Ultra-fast PCIe 4.0 Type B card"),
        memoryCard(seed: "nx-f2pro-128", brand: "Nextorage", name: "Nextorage NX-F2PRO 128GB SDXC UHS-II V90",
                   modelCode: "NX-F2PRO128G", series: "SD UHS-II", cardType: "SDXC UHS-II",
                   capacityGB: 128, readMBs: 300, writeMBs: 299, speedClass: "UHS-II V90",
                   weightGrams: 2, year: 2023, notes: "pSLC UHS-II V90 SD card for rapid buffer clearing"),
        memoryCard(seed: "nx-f2pro-256", brand: "Nextorage", name: "Nextorage NX-F2PRO 256GB SDXC UHS-II V90",
                   modelCode: "NX-F2PRO256G", series: "SD UHS-II", cardType: "SDXC UHS-II",
                   capacityGB: 256, readMBs: 300, writeMBs: 299, speedClass: "UHS-II V90",
                   weightGrams: 2, year: 2023, notes: "High-endurance pSLC UHS-II V90 SDXC"),
        // Delkin Devices (5)
        memoryCard(seed: "ddca-p240", brand: "Delkin Devices", name: "Delkin POWER 240GB CFexpress 4.0 Type A",
                   modelCode: "DDCA-P240", series: "CFexpress A", cardType: "CFexpress Type A",
                   capacityGB: 240, readMBs: 1830, writeMBs: 1720, speedClass: "CFexpress 4.0 · VPG400",
                   weightGrams: 3, year: 2024, notes: "48-hour replacement guarantee; shock/water resistant"),
        memoryCard(seed: "ddca-p480", brand: "Delkin Devices", name: "Delkin POWER 480GB CFexpress 4.0 Type A",
                   modelCode: "DDCA-P480", series: "CFexpress A", cardType: "CFexpress Type A",
                   capacityGB: 480, readMBs: 1830, writeMBs: 1720, speedClass: "CFexpress 4.0 · VPG400",
                   weightGrams: 3, year: 2024, notes: "Sustained cinema & burst shooting Type A"),
        memoryCard(seed: "ddcfxb-b325", brand: "Delkin Devices", name: "Delkin BLACK 325GB CFexpress 4.0 Type B",
                   modelCode: "DDCFXB-B325", series: "CFexpress B", cardType: "CFexpress Type B",
                   capacityGB: 325, readMBs: 3530, writeMBs: 3250, speedClass: "CFexpress 4.0 · VPG400",
                   weightGrams: 10, year: 2024, notes: "Serialized ruggedized pro card with 48h swap"),
        memoryCard(seed: "ddsdbk-128", brand: "Delkin Devices", name: "Delkin BLACK 128GB SDXC UHS-II V90",
                   modelCode: "DDSDBK-128", series: "SD UHS-II", cardType: "SDXC UHS-II",
                   capacityGB: 128, readMBs: 300, writeMBs: 260, speedClass: "UHS-II V90",
                   weightGrams: 2, year: 2023, notes: "Ribless molded waterproof UHS-II card"),
        memoryCard(seed: "ddsdbk-256", brand: "Delkin Devices", name: "Delkin BLACK 256GB SDXC UHS-II V90",
                   modelCode: "DDSDBK-256", series: "SD UHS-II", cardType: "SDXC UHS-II",
                   capacityGB: 256, readMBs: 300, writeMBs: 260, speedClass: "UHS-II V90",
                   weightGrams: 2, year: 2023, notes: "Rugged ribless housing 3× stronger than standard SD"),
        // OWC Atlas Pro CFexpress 4.0 Type A (2)
        memoryCard(seed: "owc-atlp-cfea-480", brand: "OWC", name: "OWC Atlas Pro 480GB CFexpress 4.0 Type A",
                   modelCode: "OWC-ATLP-CFEA-480", series: "CFexpress A", cardType: "CFexpress Type A",
                   capacityGB: 480, readMBs: 1850, writeMBs: 1700, speedClass: "CFexpress 4.0 · VPG200",
                   weightGrams: 3, year: 2024, notes: "Includes Type A-to-B adapter; VPG200 certified"),
        memoryCard(seed: "owc-atlp-cfea-960", brand: "OWC", name: "OWC Atlas Pro 960GB CFexpress 4.0 Type A",
                   modelCode: "OWC-ATLP-CFEA-960", series: "CFexpress A", cardType: "CFexpress Type A",
                   capacityGB: 960, readMBs: 1850, writeMBs: 1700, speedClass: "CFexpress 4.0 · VPG200",
                   weightGrams: 3, year: 2024, notes: "Nearly 1TB capacity for all-day race coverage"),
    ]

    // MARK: - 2. Pro Audio Recorders, Lavaliers, Timecode & Headphones (18)

    static let proAudioAndMonitoring: [GearCatalogEntry] = [
        // Field Recorders (7)
        audioItem(seed: "zoom-f3", brand: "Zoom", name: "Zoom F3 32-Bit Float Field Recorder",
                  modelCode: "ZOM-F3", series: "Field Recorder", interfaceType: "2× Locking XLR · USB-C",
                  batteryType: "2× AA / USB-C PD", weightGrams: 242, year: 2022,
                  extra: [(key: "depth", label: "Recording", value: "32-bit float · 192 kHz")],
                  notes: "No gain setting needed; handles loud exhausts without clipping"),
        audioItem(seed: "zoom-f6", brand: "Zoom", name: "Zoom F6 6-Input 32-Bit Float Recorder",
                  modelCode: "ZOM-F6", series: "Field Recorder", interfaceType: "6× XLR · 3.5mm TC · USB-C",
                  batteryType: "4× AA / NP-F / USB-C", weightGrams: 520, year: 2019,
                  extra: [(key: "depth", label: "Recording", value: "32-bit float · 14-track")],
                  notes: "Compact multi-track recorder with precision timecode"),
        audioItem(seed: "zoom-h6essential", brand: "Zoom", name: "Zoom H6essential 6-Track 32-Bit Float Recorder",
                  modelCode: "ZOM-H6E", series: "Field Recorder", polarPattern: "X/Y Stereo (swap capsule)",
                  interfaceType: "4× XLR/TRS · USB-C", batteryType: "4× AA / USB-C", weightGrams: 381, year: 2024,
                  extra: [(key: "depth", label: "Recording", value: "32-bit float · 96 kHz")],
                  notes: "32-bit float handheld recorder with detachable X/Y mic"),
        audioItem(seed: "zoom-h4essential", brand: "Zoom", name: "Zoom H4essential 4-Track 32-Bit Float Recorder",
                  modelCode: "ZOM-H4E", series: "Field Recorder", polarPattern: "X/Y Stereo",
                  interfaceType: "2× XLR/TRS · USB-C", batteryType: "2× AA / USB-C", weightGrams: 226, year: 2024,
                  extra: [(key: "depth", label: "Recording", value: "32-bit float · 96 kHz")],
                  notes: "Lightweight 4-track ambient & interview recorder"),
        audioItem(seed: "zoom-h1essential", brand: "Zoom", name: "Zoom H1essential Pocket 32-Bit Float Recorder",
                  modelCode: "ZOM-H1E", series: "Field Recorder", polarPattern: "X/Y Stereo",
                  interfaceType: "3.5mm Mic/Line · USB-C", batteryType: "2× AAA / USB-C", weightGrams: 92, year: 2024,
                  extra: [(key: "depth", label: "Recording", value: "32-bit float · 96 kHz")],
                  notes: "Ultra-compact pocket recorder for trackside engine notes"),
        audioItem(seed: "tascam-x8", brand: "Tascam", name: "Tascam Portacapture X8 8-Track Recorder",
                  modelCode: "TSC-PCX8", series: "Field Recorder", polarPattern: "Detachable 14.6mm Condenser",
                  interfaceType: "4× XLR/TRS · USB-C", batteryType: "4× AA / USB-C", weightGrams: 381, year: 2022,
                  extra: [(key: "depth", label: "Recording", value: "32-bit float · 192 kHz")],
                  notes: "Color touchscreen multi-track recorder with app control"),
        audioItem(seed: "tascam-x6", brand: "Tascam", name: "Tascam Portacapture X6 6-Track Recorder",
                  modelCode: "TSC-PCX6", series: "Field Recorder", polarPattern: "Adjustable A-B / X-Y",
                  interfaceType: "2× XLR · USB-C", batteryType: "4× AA / USB-C", weightGrams: 265, year: 2023,
                  extra: [(key: "depth", label: "Recording", value: "32-bit float · 96 kHz")],
                  notes: "Compact 32-bit float recorder with dual built-in condensers"),

        // Lavalier Microphones (5)
        audioItem(seed: "sony-ecm-lv1", brand: "Sony", name: "Sony ECM-LV1 Compact Stereo Lavalier",
                  modelCode: "ECM-LV1", series: "Lavalier Mic", polarPattern: "Omnidirectional Stereo",
                  interfaceType: "3.5mm TRS Plug-in Power", batteryType: "Plug-in Power", weightGrams: 12, year: 2021,
                  notes: "Compact stereo clip-on mic for Sony wireless kits"),
        audioItem(seed: "snh-me2-ii", brand: "Sennheiser", name: "Sennheiser ME 2-II Omni Lavalier",
                  modelCode: "SNH-ME2-II", series: "Lavalier Mic", polarPattern: "Omnidirectional",
                  interfaceType: "Locking 3.5mm TRS", batteryType: "Plug-in Power", weightGrams: 18, year: 2017,
                  notes: "Speech-optimized broadcast lavalier for wireless transmitters"),
        audioItem(seed: "snh-mke2", brand: "Sennheiser", name: "Sennheiser MKE 2 Gold Sub-Miniature Lavalier",
                  modelCode: "SNH-MKE2", series: "Lavalier Mic", polarPattern: "Omnidirectional",
                  interfaceType: "Locking 3.5mm TRS", batteryType: "Plug-in Power", weightGrams: 14, year: 2015,
                  notes: "Sweat-resistant umbrella diaphragm broadcast standard"),
        audioItem(seed: "dpa-4060-core", brand: "DPA", name: "DPA 4060 CORE Omni Lavalier",
                  modelCode: "DPA-4060C", series: "Lavalier Mic", polarPattern: "Omnidirectional",
                  interfaceType: "MicroDot (adapter required)", batteryType: "Plug-in Power", weightGrams: 8, year: 2018,
                  notes: "Reference-grade miniature lavalier with MicroDot modularity"),
        audioItem(seed: "rode-lavalier-ii", brand: "RØDE", name: "RØDE Lavalier II Low-Profile Mic",
                  modelCode: "RODE-LAV2", series: "Lavalier Mic", polarPattern: "Omnidirectional",
                  interfaceType: "Locking 3.5mm TRS", batteryType: "Plug-in Power", weightGrams: 9, year: 2021,
                  notes: "Flat capsule design easily concealed under race suits"),

        // Timecode Sync (2)
        audioItem(seed: "tentacle-sync-e", brand: "Tentacle Sync", name: "Tentacle Sync E mkII Timecode Generator",
                  modelCode: "TS-E2", series: "Timecode Sync", interfaceType: "3.5mm LTC · Bluetooth · USB-C",
                  batteryType: "Built-in LiPo (50h)", weightGrams: 30, year: 2022,
                  notes: "Tiny jam-sync LTC timecode box with phone app monitoring"),
        audioItem(seed: "deity-tc1", brand: "Deity", name: "Deity TC-1 Wireless Timecode Box",
                  modelCode: "DTY-TC1", series: "Timecode Sync", interfaceType: "Locking 3.5mm · Bluetooth · OLED",
                  batteryType: "Built-in LiPo (28h)", weightGrams: 41, year: 2022,
                  notes: "Wireless-sync timecode box with onboard scratch mic & OLED"),

        // Monitoring Headphones (4)
        audioItem(seed: "sony-mdr-7506", brand: "Sony", name: "Sony MDR-7506 Studio Monitor Headphones",
                  modelCode: "MDR-7506", series: "Headphones", interfaceType: "3.5mm / 1/4\" Coiled Cable",
                  batteryType: "Passive", weightGrams: 230, year: 1991,
                  notes: "Industry-standard foldable closed-back monitoring headphones"),
        audioItem(seed: "sony-mdr-m1", brand: "Sony", name: "Sony MDR-M1 Reference Closed-Back Headphones",
                  modelCode: "MDR-M1", series: "Headphones", interfaceType: "3.5mm / 1/4\" Detachable",
                  batteryType: "Passive", weightGrams: 216, year: 2024,
                  notes: "Modern lightweight successor for field editing & mixing"),
        audioItem(seed: "snh-hd25", brand: "Sennheiser", name: "Sennheiser HD 25 On-Ear Monitor Headphones",
                  modelCode: "SNH-HD25", series: "Headphones", interfaceType: "3.5mm / 1/4\" Cable",
                  batteryType: "Passive", weightGrams: 140, year: 2016,
                  notes: "High SPL isolation ideal for loud pit lanes and paddocks"),
        audioItem(seed: "at-m50x", brand: "Audio-Technica", name: "Audio-Technica ATH-M50x Monitor Headphones",
                  modelCode: "ATH-M50X", series: "Headphones", interfaceType: "3.5mm Detachable Cable",
                  batteryType: "Passive", weightGrams: 285, year: 2014,
                  notes: "Collapsible closed-back monitors with 90° swiveling earcups"),
    ]

    // MARK: - 3. Light Modifiers, Softboxes, Stands & Reflectors (14)

    static let lightModifiersAndStands: [GearCatalogEntry] = [
        // Modifiers (10)
        lightingAccessory(seed: "magmod-sphere2", brand: "MagMod", name: "MagMod MagSphere 2 Diffuser",
                          modelCode: "MM-SPHERE2", series: "Light Modifier", interfaceType: "Magnetic MagGrip 2",
                          material: "Silicone", weightGrams: 130, year: 2022,
                          notes: "Collapsible omnidirectional bounce diffuser for speedlights"),
        lightingAccessory(seed: "magmod-grid2", brand: "MagMod", name: "MagMod MagGrid 2 Honeycomb Grid",
                          modelCode: "MM-GRID2", series: "Light Modifier", interfaceType: "Magnetic MagGrip 2",
                          material: "Silicone", weightGrams: 75, year: 2022,
                          notes: "40° beam-control grid stackable on speedlights"),
        lightingAccessory(seed: "magmod-bounce2", brand: "MagMod", name: "MagMod MagBounce 2 Bounce Card",
                          modelCode: "MM-BOUNCE2", series: "Light Modifier", interfaceType: "Magnetic MagGrip 2",
                          material: "Silicone", weightGrams: 110, year: 2022,
                          notes: "Compact white bounce modifier for event & paddock portraits"),
        lightingAccessory(seed: "godox-ad-s60s", brand: "Godox", name: "Godox AD-S60S 60cm Octagonal Softbox",
                          modelCode: "GDX-ADS60S", series: "Light Modifier", interfaceType: "Godox Mount",
                          material: "Fabric / Steel", weightGrams: 820, year: 2020,
                          notes: "Quick-fold umbrella softbox with grid for AD300Pro/AD400Pro"),
        lightingAccessory(seed: "godox-s2", brand: "Godox", name: "Godox S2 Bowens Speedlight Bracket",
                          modelCode: "GDX-S2", series: "Light Modifier", interfaceType: "Bowens S-Mount",
                          material: "ABS Polymer", weightGrams: 560, year: 2019,
                          notes: "Fits round-head V1/V100, rectangular flashes, and AD200Pro"),
        lightingAccessory(seed: "godox-ml-cd15", brand: "Godox", name: "Godox ML-CD15 Diffusion Dome",
                          modelCode: "GDX-MLCD15", series: "Light Modifier", interfaceType: "Godox / Round / Bowens Adapter",
                          material: "Silicone", weightGrams: 245, year: 2022,
                          notes: "Collapsible silicone dome for speedlights & mini LEDs"),
        lightingAccessory(seed: "aputure-ld3", brand: "Aputure", name: "Aputure Light Dome III 90cm Softbox",
                          modelCode: "APU-LD3", series: "Light Modifier", interfaceType: "Bowens S-Mount",
                          material: "Aluminum / Ripstop Fabric", weightGrams: 2240, year: 2023,
                          notes: "Flat-pack quick-setup parabolic softbox for interviews"),
        lightingAccessory(seed: "aputure-ldm3", brand: "Aputure", name: "Aputure Light Dome Mini III 60cm Softbox",
                          modelCode: "APU-LDM3", series: "Light Modifier", interfaceType: "Bowens S-Mount",
                          material: "Aluminum / Ripstop Fabric", weightGrams: 1700, year: 2023,
                          notes: "Compact flat-pack modifier for mobile rigs"),
        lightingAccessory(seed: "aputure-lantern90", brand: "Aputure", name: "Aputure Lantern 90 Omnidirectional Softbox",
                          modelCode: "APU-LNT90", series: "Light Modifier", interfaceType: "Bowens S-Mount",
                          material: "Fabric / Steel", weightGrams: 2590, year: 2021,
                          notes: "90cm spherical softbox with removable skirt flaps"),
        lightingAccessory(seed: "aputure-spot-mini", brand: "Aputure", name: "Aputure Spotlight Mini Zoom Projection Lens",
                          modelCode: "APU-SMZ", series: "Light Modifier", interfaceType: "Bowens S-Mount (15–30°)",
                          material: "Aluminum / Glass", weightGrams: 4400, year: 2022,
                          notes: "Optical zoom projection attachment with gobos"),

        // Light Stands & Reflectors (4)
        lightingAccessory(seed: "manfrotto-5001b", brand: "Manfrotto", name: "Manfrotto 5001B Nano Light Stand (190cm)",
                          modelCode: "MAN-5001B", series: "Light Stand", interfaceType: "5/8\" Stud · 1/4\" & 3/8\"",
                          material: "Aluminum", weightGrams: 930, year: 2015,
                          extra: [(key: "load", label: "Max Load", value: "1.5 kg"), (key: "folded", label: "Folded", value: "49 cm")],
                          notes: "Ultralight travel stand that clips onto backpacks"),
        lightingAccessory(seed: "manfrotto-1004bac", brand: "Manfrotto", name: "Manfrotto 1004BAC Master Stand (366cm)",
                          modelCode: "MAN-1004BAC", series: "Light Stand", interfaceType: "5/8\" Stud · Air Cushioned",
                          material: "Aluminum", weightGrams: 3000, year: 2015,
                          extra: [(key: "load", label: "Max Load", value: "9 kg"), (key: "folded", label: "Folded", value: "107 cm")],
                          notes: "Stackable air-cushioned studio and location stand"),
        lightingAccessory(seed: "avenger-a2033l", brand: "Avenger", name: "Avenger A2033L Turtle Base C-Stand (328cm)",
                          modelCode: "AVG-A2033L", series: "Light Stand", interfaceType: "5/8\" Stud · Detachable Base",
                          material: "Chrome Steel", weightGrams: 5400, year: 2016,
                          extra: [(key: "load", label: "Max Load", value: "10 kg")],
                          notes: "Heavy-duty wind-resistant location C-stand"),
        lightingAccessory(seed: "neewer-5in1-110", brand: "Neewer", name: "Neewer 5-in-1 Collapsible Reflector (110cm)",
                          modelCode: "NWR-REF110", series: "Light Modifier", interfaceType: "Handheld / Clip",
                          material: "Ripstop Fabric", weightGrams: 680, year: 2020,
                          notes: "Silver, gold, white, black, and translucent diffuser disc"),
    ]

    // MARK: - 4. Cables, Tether Gear, Docks & Travel Routers (18)

    static let cablesDocksAndRouters: [GearCatalogEntry] = [
        accessory(seed: "tt-tether-cc-ra15", brand: "Tether Tools", name: "TetherPro USB-C to USB-C Right-Angle (15ft / 4.6m)",
                  modelCode: "TT-CUC15RA-ORG", series: "Cables & Tether", interfaceType: "USB-C 3.2 Gen 2 (10Gbps)",
                  material: "Shielded Copper", weightGrams: 210, year: 2022,
                  notes: "High-vis orange right-angle tether cable for iPad/Mac"),
        accessory(seed: "tt-tether-cc-15", brand: "Tether Tools", name: "TetherPro USB-C to USB-C Straight (15ft / 4.6m)",
                  modelCode: "TT-CUC15-ORG", series: "Cables & Tether", interfaceType: "USB-C 3.2 Gen 2 (10Gbps)",
                  material: "Shielded Copper", weightGrams: 205, year: 2022,
                  notes: "Shielded straight tether cable with 60W PD"),
        accessory(seed: "tt-tetherguard", brand: "Tether Tools", name: "TetherGuard LeverLock Plate",
                  modelCode: "TT-TG-LLP", series: "Cables & Tether", interfaceType: "Arca-Swiss Compatible",
                  material: "Aluminum", weightGrams: 54, year: 2023,
                  notes: "Protects camera USB-C port from tether snags"),
        accessory(seed: "apple-tb4-18", brand: "Apple", name: "Apple Thunderbolt 4 Pro Cable (1.8m)",
                  modelCode: "APL-MW5G3", series: "Cables & Tether", interfaceType: "Thunderbolt 4 / USB4 · 100W",
                  material: "Braided", weightGrams: 82, year: 2023,
                  notes: "40Gbps tangle-free braided cable for SSDs & docks"),
        accessory(seed: "apple-tb5-10", brand: "Apple", name: "Apple Thunderbolt 5 Pro Cable (1.0m)",
                  modelCode: "APL-MC9C4", series: "Cables & Tether", interfaceType: "Thunderbolt 5 · 120Gbps / 240W",
                  material: "Braided", weightGrams: 68, year: 2024,
                  notes: "80Gbps bidirectional / 240W PD next-gen SSD cable"),
        accessory(seed: "apple-usbc-240w", brand: "Apple", name: "Apple 240W USB-C Woven Charge Cable (2m)",
                  modelCode: "APL-MYQT3", series: "Cables & Tether", interfaceType: "USB-C 2.0 · 240W PD",
                  material: "Woven", weightGrams: 55, year: 2023,
                  notes: "Full 240W EPR woven charging cable"),
        accessory(seed: "anker-prime-240w-c", brand: "Anker", name: "Anker Prime USB-C to USB-C Cable (240W, 6ft)",
                  modelCode: "ANK-A88E2", series: "Cables & Tether", interfaceType: "USB-C · 240W EPR",
                  material: "Upcycled Braided", weightGrams: 62, year: 2024,
                  notes: "Ultra-flexible cold-weather charging cable"),
        accessory(seed: "anker-usb4-100w", brand: "Anker", name: "Anker 515 USB4 Cable (40Gbps / 240W, 3.3ft)",
                  modelCode: "ANK-A8488", series: "Cables & Tether", interfaceType: "USB4 40Gbps · 240W",
                  material: "Silicone / TPE", weightGrams: 58, year: 2023,
                  notes: "Short high-speed cable for CFexpress 4.0 readers & SSDs"),
        accessory(seed: "kb-hdmi21-coil", brand: "Kondor Blue", name: "Kondor Blue Ultra-Thin Coiled HDMI 2.1 (14–28\")",
                  modelCode: "KB-HDMI21-COIL", series: "Cables & Tether", interfaceType: "Full HDMI 2.1 (8K60)",
                  material: "Braided", weightGrams: 46, year: 2023,
                  notes: "Coiled camera-to-monitor cable supporting 4K120 / 8K60"),
        accessory(seed: "kb-micro-hdmi-coil", brand: "Kondor Blue", name: "Kondor Blue Micro-HDMI to Full HDMI Coiled",
                  modelCode: "KB-MHDMI-COIL", series: "Cables & Tether", interfaceType: "Micro-HDMI to HDMI 2.0",
                  material: "Braided", weightGrams: 38, year: 2022,
                  notes: "For compact bodies like Sony α7C II / ZV-E1"),
        accessory(seed: "kb-dtap-fz100", brand: "Kondor Blue", name: "Kondor Blue D-Tap to Sony NP-FZ100 Dummy Battery",
                  modelCode: "KB-DTAP-FZ100", series: "Cables & Tether", interfaceType: "D-Tap to NP-FZ100 (Regulated)",
                  material: "Braided", weightGrams: 52, year: 2022,
                  notes: "Powers Sony bodies continuously from V-Mount packs"),
        accessory(seed: "sr-usbc-clamp", brand: "SmallRig", name: "SmallRig HDMI & USB-C Cable Clamp",
                  modelCode: "SR-3666", series: "Cables & Tether", interfaceType: "Cage-Mount Thumbscrew",
                  material: "Aluminum", weightGrams: 42, year: 2022,
                  notes: "Prevents accidental unplugging during run-and-gun shoots"),
        accessory(seed: "sr-dtap-usbc", brand: "SmallRig", name: "SmallRig D-Tap to USB-C PD 65W Cable",
                  modelCode: "SR-4445", series: "Cables & Tether", interfaceType: "D-Tap to USB-C PD (65W)",
                  material: "Braided", weightGrams: 50, year: 2024,
                  notes: "Bi-directional charging from V-Mount to camera or iPad"),
        accessory(seed: "caldigit-element", brand: "CalDigit", name: "CalDigit Element Hub (Thunderbolt 4)",
                  modelCode: "CD-ELEMENT-TB4", series: "Cables & Tether", interfaceType: "4× TB4 / 4× USB-A · 60W Host",
                  material: "Aluminum", weightGrams: 188, year: 2021,
                  notes: "Compact multi-SSD and card-reader field hub"),
        accessory(seed: "caldigit-ts4", brand: "CalDigit", name: "CalDigit TS4 Thunderbolt 4 Dock (18-Port)",
                  modelCode: "CD-TS4", series: "Cables & Tether", interfaceType: "18-Port TB4 · 2.5GbE · 98W",
                  material: "Aluminum", weightGrams: 640, year: 2022,
                  notes: "Hotel/studio ingest station with SD/microSD UHS-II & 2.5GbE"),
        accessory(seed: "glinet-beryl-ax", brand: "GL.iNet", name: "GL.iNet Beryl AX (GL-MT3000) Travel Router",
                  modelCode: "GL-MT3000", series: "Cables & Tether", interfaceType: "Wi-Fi 6 · 2.5GbE · WireGuard",
                  material: "ABS Polymer", weightGrams: 196, year: 2023,
                  notes: "Creates private LAN for camera FTP + iPad/OpenClaw sync"),
        accessory(seed: "glinet-slate-ax", brand: "GL.iNet", name: "GL.iNet Slate AX (GL-AXT1800) Travel Router",
                  modelCode: "GL-AXT1800", series: "Cables & Tether", interfaceType: "Wi-Fi 6 · 3× GbE · VPN",
                  material: "ABS Polymer", weightGrams: 245, year: 2022,
                  notes: "Dual-band gigabit travel router with microSD NAS share"),
        accessory(seed: "glinet-opal", brand: "GL.iNet", name: "GL.iNet Opal (GL-SFT1200) Pocket Router",
                  modelCode: "GL-SFT1200", series: "Cables & Tether", interfaceType: "Wi-Fi 5 · 3× GbE · USB-C",
                  material: "ABS Polymer", weightGrams: 185, year: 2021,
                  notes: "Ultracompact backup router for field FTP transfers"),
    ]

    // MARK: - 5. Motorsport Gimbal Heads, Ball Heads, Monopods & Tripods (14)

    static let proSupportAndHeads: [GearCatalogEntry] = [
        // Support Heads (6)
        supportItem(seed: "wimberley-wh200", brand: "Wimberley", name: "Wimberley WH-200 Mk II Gimbal Head",
                    modelCode: "WMB-WH200-2", series: "Support Head", material: "Anodized Aluminum",
                    maxLoadKg: 25.0, weightGrams: 1420, year: 2016,
                    notes: "Gold-standard motorsport super-telephoto panning gimbal head"),
        supportItem(seed: "rrs-bh55-lr", brand: "Really Right Stuff", name: "RRS BH-55 LR Ball Head",
                    modelCode: "RRS-BH55-LR", series: "Support Head", material: "CNC Aluminum",
                    maxLoadKg: 23.0, weightGrams: 862, year: 2018,
                    notes: "Flagship heavy-duty low-profile ball head with lever clamp"),
        supportItem(seed: "rrs-bh40-lr", brand: "Really Right Stuff", name: "RRS BH-40 LR Ball Head",
                    modelCode: "RRS-BH40-LR", series: "Support Head", material: "CNC Aluminum",
                    maxLoadKg: 8.2, weightGrams: 465, year: 2018,
                    notes: "Compact travel ball head for mirrorless telephoto kits"),
        supportItem(seed: "arca-z1-classic", brand: "Arca-Swiss", name: "Arca-Swiss Monoball Z1+ Classic (QuickSet)",
                    modelCode: "AS-Z1PLUS", series: "Support Head", material: "Aluminum",
                    maxLoadKg: 59.0, weightGrams: 675, year: 2017,
                    notes: "Aspherical ball resists creep with heavy lenses"),
        supportItem(seed: "manfrotto-mhxpro-3w", brand: "Manfrotto", name: "Manfrotto MHXPRO-3W 3-Way Pan/Tilt Head",
                    modelCode: "MAN-MHXPRO3W", series: "Support Head", material: "Aluminum",
                    maxLoadKg: 12.0, weightGrams: 1000, year: 2015,
                    notes: "Retractable handles with friction control for architecture/paddock"),
        supportItem(seed: "manfrotto-mvh502ah", brand: "Manfrotto", name: "Manfrotto MVH502AH Pro Fluid Video Head",
                    modelCode: "MAN-MVH502AH", series: "Support Head", material: "Aluminum",
                    maxLoadKg: 7.0, weightGrams: 1690, year: 2014,
                    notes: "Smooth fluid drag for video panning and track action"),

        // Monopods (2)
        supportItem(seed: "sirui-p325fl", brand: "Sirui", name: "Sirui P-325FL Carbon Fiber Monopod",
                    modelCode: "SIR-P325FL", series: "Monopod", material: "Carbon Fiber",
                    maxLoadKg: 10.0, maxHeightCm: 170, foldedLengthCm: 63, weightGrams: 1200, year: 2022,
                    notes: "Quick-release modular base with fluid panning foot"),
        supportItem(seed: "sirui-svm165", brand: "Sirui", name: "Sirui SVM-165 Rapid One-Step Carbon Monopod",
                    modelCode: "SIR-SVM165", series: "Monopod", material: "Carbon Fiber",
                    maxLoadKg: 10.0, maxHeightCm: 165, foldedLengthCm: 82, weightGrams: 1520, year: 2023,
                    notes: "Single-twist height extension ideal for fast trackside moves"),

        // Tripods (6)
        supportItem(seed: "rrs-tvc33-mk2", brand: "Really Right Stuff", name: "RRS TVC-33 Mk2 Versa Carbon Tripod",
                    modelCode: "RRS-TVC33-2", series: "Tripod", material: "Carbon Fiber",
                    maxLoadKg: 23.0, maxHeightCm: 169, foldedLengthCm: 67, weightGrams: 2040, year: 2018,
                    notes: "Rigid 3-section platform built for 400mm/600mm primes"),
        supportItem(seed: "rrs-tvc24l", brand: "Really Right Stuff", name: "RRS TVC-24L Versa Tall Carbon Tripod",
                    modelCode: "RRS-TVC24L", series: "Tripod", material: "Carbon Fiber",
                    maxLoadKg: 18.0, maxHeightCm: 173, foldedLengthCm: 60, weightGrams: 1630, year: 2018,
                    notes: "Tall lightweight 4-section carbon travel tripod"),
        supportItem(seed: "benro-tma38cl", brand: "Benro", name: "Benro Mach3 TMA38CL Carbon Tripod",
                    modelCode: "BNR-TMA38CL", series: "Tripod", material: "Carbon Fiber",
                    maxLoadKg: 16.0, maxHeightCm: 177, foldedLengthCm: 63, weightGrams: 2050, year: 2017,
                    notes: "High-value 9x carbon tripod with convertible monopod leg"),
        supportItem(seed: "pd-pro-tripod", brand: "Peak Design", name: "Peak Design Pro Tripod (Carbon Fiber)",
                    modelCode: "PD-PT-CB-1", series: "Tripod", material: "Carbon Fiber",
                    maxLoadKg: 18.1, maxHeightCm: 168, foldedLengthCm: 50, weightGrams: 1700, year: 2025,
                    notes: "Expanded capacity pro tripod with Arca fluid ball head"),
        supportItem(seed: "sr-freeblazer-ad100", brand: "SmallRig", name: "SmallRig FreeBlazer Heavy-Duty Carbon Tripod AD-100",
                    modelCode: "SR-3989", series: "Tripod", material: "Carbon Fiber",
                    maxLoadKg: 25.0, maxHeightCm: 197, foldedLengthCm: 99, weightGrams: 5000, year: 2023,
                    notes: "One-step lever-lock video tripod with 75mm bowl fluid head"),
        supportItem(seed: "sr-ct210", brand: "SmallRig", name: "SmallRig CT210 Video/Photo Carbon Travel Tripod",
                    modelCode: "SR-4465", series: "Tripod", material: "Carbon Fiber",
                    maxLoadKg: 15.0, maxHeightCm: 192, foldedLengthCm: 61, weightGrams: 2530, year: 2024,
                    notes: "Versatile hybrid carbon tripod with quick-release head"),
    ]

    // MARK: - 6. Telephoto Covers, Bags & Hard Cases (12)

    static let telephotoCoversAndBags: [GearCatalogEntry] = [
        // LensCoat & OP/TECH Rain/Protection Covers (6)
        weatherItem(seed: "lc-sony-200600", brand: "LensCoat", name: "LensCoat for Sony FE 200-600mm f/5.6-6.3 G OSS",
                    modelCode: "LC-S200600", series: "Rain Cover", interfaceType: "Slip-On Sleeve",
                    material: "Closed-Cell Neoprene", weightGrams: 160, year: 2020,
                    custom: [(key: "fit", label: "Fit", value: "SEL200600G"), (key: "weather", label: "Protection", value: "Impact + thermal + splash")],
                    notes: "Protects telephoto barrel from rain, gravel, and bumps"),
        weatherItem(seed: "lc-sony-400gm", brand: "LensCoat", name: "LensCoat for Sony FE 400mm f/2.8 GM OSS",
                    modelCode: "LC-S40028", series: "Rain Cover", interfaceType: "Slip-On Sleeve",
                    material: "Closed-Cell Neoprene", weightGrams: 210, year: 2019,
                    custom: [(key: "fit", label: "Fit", value: "SEL400F28GM"), (key: "weather", label: "Protection", value: "Impact + splash")],
                    notes: "Tailored sleeve with clear plastic switch window"),
        weatherItem(seed: "lc-sony-600gm", brand: "LensCoat", name: "LensCoat for Sony FE 600mm f/4 GM OSS",
                    modelCode: "LC-S6004", series: "Rain Cover", interfaceType: "Slip-On Sleeve",
                    material: "Closed-Cell Neoprene", weightGrams: 250, year: 2020,
                    custom: [(key: "fit", label: "Fit", value: "SEL600F40GM"), (key: "weather", label: "Protection", value: "Impact + splash")],
                    notes: "Full-length super-telephoto protective neoprene cover"),
        weatherItem(seed: "lc-sony-70200gm2", brand: "LensCoat", name: "LensCoat for Sony FE 70-200mm f/2.8 GM OSS II",
                    modelCode: "LC-S70200282", series: "Rain Cover", interfaceType: "Slip-On Sleeve",
                    material: "Closed-Cell Neoprene", weightGrams: 110, year: 2022,
                    custom: [(key: "fit", label: "Fit", value: "SEL70200GM2"), (key: "weather", label: "Protection", value: "Impact + splash")],
                    notes: "Preserves white barrel resale value on trackside shoots"),
        weatherItem(seed: "lc-sony-300gm", brand: "LensCoat", name: "LensCoat for Sony FE 300mm f/2.8 GM OSS",
                    modelCode: "LC-S30028", series: "Rain Cover", interfaceType: "Slip-On Sleeve",
                    material: "Closed-Cell Neoprene", weightGrams: 145, year: 2024,
                    custom: [(key: "fit", label: "Fit", value: "SEL300F28GM"), (key: "weather", label: "Protection", value: "Impact + splash")],
                    notes: "Snug protective sleeve for Sony's ultralight 300mm GM"),
        weatherItem(seed: "optech-rainsleeve", brand: "OP/TECH", name: "OP/TECH USA Rainsleeve (2-Pack)",
                    modelCode: "OPT-9001132", series: "Rain Cover", interfaceType: "Drawstring Hood",
                    material: "Polyethylene", weightGrams: 35, year: 2015,
                    custom: [(key: "fit", label: "Fit", value: "Up to 18\" lens"), (key: "weather", label: "Protection", value: "Emergency rain shield")],
                    notes: "Disposable featherweight backup rain sleeves for every bag"),

        // Backpacks & Hard Cases (6)
        weatherItem(seed: "wandrd-prvke-31", brand: "WANDRD", name: "WANDRD PRVKE 31L V4 Photo Backpack",
                    modelCode: "WND-PK31-V4", series: "Camera Backpack", interfaceType: "Side Access + Roll-Top",
                    material: "Tarpaulin / Ballistic Nylon", weightGrams: 1500, year: 2024,
                    custom: [(key: "capacity", label: "Volume", value: "31–36L"), (key: "weather", label: "Rating", value: "Weather-resistant")],
                    notes: "Everyday travel backpack with expandable roll-top"),
        weatherItem(seed: "wandrd-prvke-21", brand: "WANDRD", name: "WANDRD PRVKE 21L V4 Photo Backpack",
                    modelCode: "WND-PK21-V4", series: "Camera Backpack", interfaceType: "Side Access + Roll-Top",
                    material: "Tarpaulin / Ballistic Nylon", weightGrams: 1300, year: 2024,
                    custom: [(key: "capacity", label: "Volume", value: "21–26L"), (key: "weather", label: "Rating", value: "Weather-resistant")],
                    notes: "Compact city & paddock backpack with laptop/iPad sleeve"),
        weatherItem(seed: "gura-kiboko-30", brand: "Gura Gear", name: "Gura Gear Kiboko 30L+ Camera Backpack",
                    modelCode: "GG-KIB30P", series: "Camera Backpack", interfaceType: "Butterfly Twin-Chamber",
                    material: "Sailcloth X-Pac VX21", weightGrams: 1850, year: 2022,
                    custom: [(key: "capacity", label: "Volume", value: "30L+"), (key: "weather", label: "Rating", value: "Rain cover included")],
                    notes: "Fits 600mm f/4 or dual bodies + super-telephoto carry-on"),
        weatherItem(seed: "fstop-tilopa-50", brand: "f-stop", name: "f-stop Tilopa 50L DuraDiamond Backpack",
                    modelCode: "FST-TIL50-DD", series: "Camera Backpack", interfaceType: "Rear Panel + ICU System",
                    material: "DuraDiamond Ripstop", weightGrams: 1900, year: 2023,
                    custom: [(key: "capacity", label: "Volume", value: "50L"), (key: "weather", label: "Rating", value: "Weather-sealed zips")],
                    notes: "Long-hike motorsport & landscape expedition pack"),
        weatherItem(seed: "tt-glass-limo", brand: "Think Tank", name: "Think Tank Glass Limo Super-Telephoto Pack",
                    modelCode: "TT-GLIMO", series: "Camera Backpack", interfaceType: "Top / Front Access",
                    material: "Ballistic Nylon", weightGrams: 1800, year: 2016,
                    custom: [(key: "fit", label: "Fit", value: "Up to 600mm f/4 + body"), (key: "weather", label: "Rating", value: "Rain cover included")],
                    notes: "Dedicated carry-on backpack for mounted super-telephoto"),
        weatherItem(seed: "pelican-1560", brand: "Pelican", name: "Pelican 1560 Protector Transport Case",
                    modelCode: "PEL-1560", series: "Roller / Hard Case", interfaceType: "Retractable Handle + Wheels",
                    material: "Polypropylene", weightGrams: 7710, year: 2015,
                    custom: [(key: "rating", label: "Protection", value: "IP67 Watertight")],
                    notes: "Deep wheeled case for strobes, chargers, and multi-body kits"),
    ]

    // MARK: - 7. Trackside Essentials, Calibration, Remotes & Cleaning (14)

    static let tracksideEssentials: [GearCatalogEntry] = [
        accessory(seed: "calibrite-cc-pp2", brand: "Calibrite", name: "Calibrite ColorChecker Passport Photo 2",
                  modelCode: "CLB-CCPP2", series: "Trackside / Utility", material: "Hard Case / Matte Pigment",
                  weightGrams: 80, year: 2021, notes: "Custom white balance & camera color profiling target"),
        accessory(seed: "sony-rmt-p1bt", brand: "Sony", name: "Sony RMT-P1BT Bluetooth Remote Commander",
                  modelCode: "RMT-P1BT", series: "Trackside / Utility", interfaceType: "Bluetooth",
                  material: "ABS Polymer", weightGrams: 46, year: 2019, notes: "Cable-free shutter, bulb, AF-ON, and video remote"),
        accessory(seed: "sony-rmt-vp2", brand: "Sony", name: "Sony RMT-VP2 Wireless Shooting Grip / Remote",
                  modelCode: "RMT-VP2", series: "Trackside / Utility", interfaceType: "Bluetooth",
                  material: "ABS Polymer", weightGrams: 35, year: 2025, notes: "Updated remote with zoom/focus/C1/movie controls"),
        accessory(seed: "3m-peltor-105", brand: "3M", name: "3M Peltor Optime 105 Over-Head Earmuffs",
                  modelCode: "3M-H10A", series: "Trackside / Utility", material: "Foam / ABS",
                  weightGrams: 265, year: 2015, extra: [(key: "nrr", label: "NRR", value: "30 dB")],
                  notes: "High-attenuation hearing protection for endurance pit lanes"),
        accessory(seed: "loop-exp2", brand: "Loop", name: "Loop Experience 2 Acoustic Earplugs",
                  modelCode: "LP-EXP2", series: "Trackside / Utility", material: "Silicone",
                  weightGrams: 18, year: 2024, extra: [(key: "snr", label: "SNR", value: "17 dB")],
                  notes: "Low-profile reusable earplugs that preserve speech clarity"),
        accessory(seed: "petzl-actik-core", brand: "Petzl", name: "Petzl ACTIK CORE 625-Lumen Headlamp",
                  modelCode: "PTZ-ACTIKC", series: "Trackside / Utility", interfaceType: "USB-C CORE Battery / AAA",
                  material: "Polycarbonate", weightGrams: 88, year: 2024,
                  notes: "Red-light mode preserves night vision in dark paddocks"),
        accessory(seed: "apple-airtag-4", brand: "Apple", name: "Apple AirTag (4-Pack)",
                  modelCode: "APL-MX542", series: "Trackside / Utility", interfaceType: "Find My / UWB",
                  material: "Stainless / Polycarbonate", weightGrams: 44, year: 2021,
                  notes: "Track Pelican cases, backpacks, and checked luggage"),
        accessory(seed: "nitecore-bb2", brand: "Nitecore", name: "Nitecore BB2 Electronic Air Blower",
                  modelCode: "NTC-BB2", series: "Cleaning / Care", interfaceType: "USB-C Rechargeable",
                  material: "Aluminum / ABS", weightGrams: 210, year: 2023,
                  notes: "33.6W cordless dust blower with HEPA intake filter"),
        accessory(seed: "nitecore-bbnano", brand: "Nitecore", name: "Nitecore BB Nano Pocket Blower",
                  modelCode: "NTC-BBNANO", series: "Cleaning / Care", interfaceType: "USB-C Rechargeable",
                  material: "Aluminum", weightGrams: 99, year: 2024,
                  notes: "Palm-sized motorized sensor & lens blower"),
        accessory(seed: "vsgo-ff-swab12", brand: "VSGO", name: "VSGO Full-Frame Sensor Swab Kit (12-Pack)",
                  modelCode: "VSGO-VS-S03E", series: "Cleaning / Care", material: "Microfiber / Alcohol-Free",
                  weightGrams: 72, year: 2020, notes: "24mm full-frame sensor cleaning swabs + fluid"),
        accessory(seed: "leatherman-wave-plus", brand: "Leatherman", name: "Leatherman Wave+ Multitool",
                  modelCode: "LM-WAVEPLUS", series: "Rigging / Tool", material: "Stainless Steel",
                  weightGrams: 241, year: 2018, notes: "18-tool field multitool (note: check carry-on blade rules)"),
        accessory(seed: "shurtape-p665-2", brand: "Shurtape", name: "Shurtape P-665 Matte Gaffer Tape (2\" × 30yd)",
                  modelCode: "SHU-P665-BLK", series: "Rigging / Tool", material: "Matte Cloth",
                  weightGrams: 340, year: 2018, notes: "Residue-free cable taping, lens marking, and quick fixes"),
        accessory(seed: "sr-magic-arm-11", brand: "SmallRig", name: "SmallRig 11\" Articulating Rosette Magic Arm",
                  modelCode: "SR-3875", series: "Rigging / Tool", interfaceType: "1/4\"-20 + Anti-Twist",
                  material: "Aluminum / Steel", weightGrams: 280, year: 2022, notes: "Mounts monitors, wireless video, or LEDs to cages"),
        accessory(seed: "sr-super-clamp", brand: "SmallRig", name: "SmallRig Crab-Shaped Super Clamp",
                  modelCode: "SR-3757B", series: "Rigging / Tool", interfaceType: "1/4\"-20 & 3/8\"-16",
                  material: "Aluminum", weightGrams: 112, year: 2023, notes: "Clamps cameras, mics, or routers to rails and fences"),
    ]

    // MARK: - 8. High-Wattage Desktop/Car Chargers, V-Mount & Power Stations (10)

    static let proPowerAndChargers: [GearCatalogEntry] = [
        // GaN Desktop & Car Chargers (5) — batteryType empty, energyCapacityWh nil
        charger(seed: "ugreen-nexode-300w", brand: "UGREEN", name: "UGREEN Nexode 300W 5-Port GaN Desktop Charger",
                modelCode: "UGR-CD333", series: "GaN / Wall Charger", powerKind: .acAdapter,
                batteryType: "", watts: 300, interfaceType: "4× USB-C (140W) · 1× USB-A",
                weightGrams: 840, year: 2023, notes: "Powers laptop, iPad Pro, and camera chargers simultaneously"),
        charger(seed: "ugreen-nexode-140w", brand: "UGREEN", name: "UGREEN Nexode 140W 3-Port GaN Wall Charger",
                modelCode: "UGR-CD289", series: "GaN / Wall Charger", powerKind: .acAdapter,
                batteryType: "", watts: 140, interfaceType: "2× USB-C (PD 3.1) · 1× USB-A",
                weightGrams: 295, year: 2022, notes: "Compact single-brick PD 3.1 charger for travel"),
        charger(seed: "satechi-145w-travel", brand: "Satechi", name: "Satechi 145W 4-Port USB-C GaN Travel Charger",
                modelCode: "SAT-ST-W145GM", series: "GaN / Wall Charger", powerKind: .acAdapter,
                batteryType: "", watts: 145, interfaceType: "4× USB-C PD 3.1 · Int'l Plugs",
                weightGrams: 342, year: 2024, notes: "Includes interchangeable EU/UK/AU/US travel adapters"),
        charger(seed: "baseus-nomos-140w", brand: "Baseus", name: "Baseus Nomos 140W 5-in-1 Desktop Station",
                modelCode: "BS-NOMOS140", series: "GaN / Wall Charger", powerKind: .acAdapter,
                batteryType: "", watts: 140, interfaceType: "3× USB-C · Retractable · Qi2",
                weightGrams: 465, year: 2024, notes: "All-in-one hotel desk charger with Qi2 pad & built-in cable"),
        charger(seed: "anker-car-167w", brand: "Anker", name: "Anker 167.5W 3-Port USB-C Car Charger",
                modelCode: "ANK-A2738", series: "GaN / Wall Charger", powerKind: .acAdapter,
                batteryType: "", watts: 167, interfaceType: "2× USB-C (100W) · 1× USB-A · 12V",
                weightGrams: 44, year: 2024, notes: "Fast-charge power banks & camera batteries between circuits"),

        // Dedicated Battery Chargers (3)
        charger(seed: "sony-bc-u1a", brand: "Sony", name: "Sony BC-U1A Single-Slot BP-U Charger / AC Adapter",
                modelCode: "BC-U1A", series: "Battery Charger", powerKind: .charger,
                batteryType: "BP-U", watts: 36, interfaceType: "AC Wall · DC 12V Out",
                weightGrams: 400, year: 2016, notes: "Standard charger for Sony FX6/FX9 BP-U batteries"),
        charger(seed: "godox-vc26t", brand: "Godox", name: "Godox VC26T 3-Bay Charger for VB26 / V1 Batteries",
                modelCode: "GDX-VC26T", series: "Battery Charger", powerKind: .charger,
                batteryType: "VB26 / VB30", watts: 60, interfaceType: "AC Input · 3-Bay Simultaneous",
                weightGrams: 420, year: 2023, notes: "Charges three V1 / V1Pro / V860III packs at once"),
        charger(seed: "idx-vl2000s", brand: "IDX", name: "IDX VL-2000S Dual Simultaneous V-Mount Charger",
                modelCode: "IDX-VL2000S", series: "Battery Charger", powerKind: .charger,
                batteryType: "V-Mount", watts: 160, interfaceType: "AC · 4-Pin XLR DC Out",
                weightGrams: 1100, year: 2019, notes: "Rapid dual-channel V-Mount charger with 100W power supply"),

        // V-Mount & Trackside Power Stations (2) — powerStations >160Wh flag airline limit
        powerPack(seed: "sr-vb155", brand: "SmallRig", name: "SmallRig VB155 Mini V-Mount Battery (155Wh)",
                  modelCode: "SR-3581", series: "V-Mount Battery", batteryType: "V-Mount / USB-C PD",
                  mAh: 10500, wh: 155.0, voltage: 14.8, watts: 100, weightGrams: 775, year: 2023,
                  notes: "High-capacity 155Wh pack (requires airline approval: 100–160Wh)"),
        powerPack(seed: "ecoflow-river3plus", brand: "EcoFlow", name: "EcoFlow RIVER 3 Plus Portable Power Station (286Wh)",
                  modelCode: "EF-RIVER3P", series: "Power Station", batteryType: "LiFePO4 · AC/USB-C/12V",
                  mAh: 77300, wh: 286.0, voltage: 3.7, watts: 600, weightGrams: 4700, year: 2024,
                  notes: "Ground-transport pit-lane power station (>160Wh, no carry-on)"),
    ]
}
