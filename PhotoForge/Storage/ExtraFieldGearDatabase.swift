import Foundation

/// Additional built-in gear: straps, cleaning, tools, cables, power banks and wireless audio.
enum ExtraFieldGearDatabase {
    static let allEntries: [GearCatalogEntry] = accessoriesAndCare + extraPowerBanks + wirelessAudio

    private static func spec(_ group: String, _ seed: String, _ key: String, _ label: String, _ value: String) -> GearCustomSpec {
        GearCustomSpec(id: SonyGearDatabase.deterministicUUID(seed: "x2.\(group).\(seed).\(key)"), label: label, value: value)
    }

    private static func accessory(_ seed: String, _ brand: String, _ name: String, _ code: String, _ series: String,
                                  _ iface: String, _ material: String, _ weight: Int, _ year: Int, _ notes: String) -> GearCatalogEntry {
        GearCatalogEntry(
            id: SonyGearDatabase.deterministicUUID(seed: "x2.acc.\(seed)"),
            brand: brand, name: name, modelCode: code, series: series, category: .accessories,
            defaultQuantity: 1, weightGrams: weight, notes: notes,
            specs: GearSpecs(releaseYear: year, interfaceType: iface, material: material),
            isBuiltIn: true
        )
    }

    private static func powerPack(_ seed: String, _ brand: String, _ name: String, _ code: String, _ battery: String,
                                  _ mAh: Int, _ wh: Double, _ volt: Double, _ watts: Int, _ weight: Int, _ year: Int) -> GearCatalogEntry {
        GearCatalogEntry(
            id: SonyGearDatabase.deterministicUUID(seed: "x2.power.\(seed)"),
            brand: brand, name: name, modelCode: code, series: "Power Bank", category: .power,
            defaultQuantity: 1, weightGrams: weight, notes: "\(Int(wh)) Wh · \(watts)W max output",
            specs: GearSpecs(releaseYear: year, powerKind: .powerBank, batteryType: battery, capacityMAh: mAh,
                             energyCapacityWh: wh, voltageV: volt, maxOutputWatts: watts),
            isBuiltIn: true
        )
    }

    private static func audio(_ seed: String, _ brand: String, _ name: String, _ code: String, _ series: String,
                              _ iface: String, _ battery: String, _ weight: Int, _ year: Int, _ notes: String) -> GearCatalogEntry {
        GearCatalogEntry(
            id: SonyGearDatabase.deterministicUUID(seed: "x2.audio.\(seed)"),
            brand: brand, name: name, modelCode: code, series: series, category: .audio,
            defaultQuantity: 1, weightGrams: weight, notes: notes,
            specs: GearSpecs(releaseYear: year, interfaceType: iface, batteryType: battery),
            isBuiltIn: true
        )
    }

    static let accessoriesAndCare: [GearCatalogEntry] = [
        accessory("peak-slide-lite", "Peak Design", "Slide Lite Camera Strap", "PD-SLL-3", "Strap / Clip", "Anchor Link", "Nylon webbing", 150, 2021, "Slim mirrorless strap, quick-adjust"),
        accessory("peak-clutch", "Peak Design", "Clutch Camera Hand Strap", "PD-CL-3", "Strap / Clip", "Anchor Link", "Nylon webbing", 63, 2021, "Adjustable hand strap for long pan sessions"),
        accessory("peak-cuff", "Peak Design", "Cuff Camera Wrist Strap", "PD-CF-3", "Strap / Clip", "Anchor Link", "Nylon webbing", 30, 2021, "Light wrist strap"),
        accessory("peak-anchors", "Peak Design", "Anchor Links 5-Pack", "PD-AL-5", "Strap / Clip", "Anchor Link", "Dyneema / Steel", 20, 2021, "Spare anchors for lugs and straps"),
        accessory("blackrapid-sport", "BlackRapid", "Sport Breathe Camera Strap", "BR-SPORT-B", "Strap / Clip", "1/4-20 Tripod Mount", "Neoprene", 230, 2020, "Sling strap that keeps the camera at the hip"),
        accessory("blackrapid-curve", "BlackRapid", "Curve Breathe Sling Strap", "BR-CURVE-B", "Strap / Clip", "1/4-20 Tripod Mount", "Mesh / Nylon", 250, 2020, "Shaped sling for telephoto bodies"),
        accessory("cotton-carrier-g3", "Cotton Carrier", "G3 Single Camera Harness", "CC-G3-SGL", "Strap / Clip", "1/4-20 Tripod Mount", "Nylon / Aluminum", 420, 2019, "Chest harness for heavy bodies"),
        accessory("capture-pro", "Peak Design", "Capture Camera Clip v3", "PD-CC-BK-3", "Strap / Clip", "Arca-Swiss Compatible", "Aluminum", 90, 2021, "Belt and backpack-strap clip"),
        accessory("spiderpro-single", "Spider Holster", "SpiderPro Single Camera System v2", "SPD-PRO-V2", "Strap / Clip", "Belt Holster", "Steel / Nylon", 380, 2021, "Holster for heavy lens-body combos"),
        accessory("lenspen-pro", "Lenspen", "LensPen Pro Kit", "LP-NLP1-KIT", "Cleaning / Care", "", "Carbon Compound", 25, 2020, "Lens cleaning pen with retractable brush"),
        accessory("zeiss-wipes", "ZEISS", "Lens Cleaning Wipes (50 pack)", "ZS-LCW-50", "Cleaning / Care", "", "Pre-moistened wipes", 120, 2020, "Individually wrapped wipes"),
        accessory("visibledust-swab", "VisibleDust", "Sensor Swabs Ultra MXD-100 Green 1.0x", "VD-MXD100-G", "Cleaning / Care", "", "Swab", 50, 2020, "Full-frame sensor cleaning swabs"),
        accessory("microfiber-xl", "Peak Design", "Microfiber Lens Cloth XL", "PD-MFC-XL", "Cleaning / Care", "", "Microfiber", 20, 2021, "Large cloth for rain days"),
        accessory("lenscoat-hoodie", "LensCoat", "LensHoodie Rain Cover Large", "LC-HOODIE-L", "Rain Cover", "", "Neoprene", 260, 2020, "Long-lens rain sleeve"),
        accessory("hexagon-kit", "Wera", "Kraftform Micro Bit Set (SmallRig tools)", "WERA-MICRO-12", "Rigging / Tool", "", "Chrome Vanadium", 190, 2020, "Hex and Torx bits for cage rigs"),
        accessory("gaffer-pro", "Gaff-Tape", "Pro Gaffer Tape 2in x 55yd Black", "GT-PRO-2BK", "Rigging / Tool", "", "Cloth tape", 430, 2020, "Matte gaffer tape for cables and flags"),
        accessory("velcro-straps", "Velcro", "ONE-WRAP Cable Ties 25-Pack", "VEL-OW-25", "Rigging / Tool", "", "Hook and loop", 90, 2020, "Reusable cable ties"),
        accessory("pelican-1450", "Pelican", "1450 Protector Case", "PEL-1450", "Roller / Hard Case", "", "Polypropylene", 2800, 2019, "Mid-size hard case for lenses and bodies"),
        accessory("nanuk-935", "Nanuk", "935 Waterproof Hard Case", "NAN-935", "Roller / Hard Case", "", "Polyurethane", 5600, 2020, "Wheeled hard case for telephoto lens"),
        accessory("ugreen-tb4", "UGREEN", "Thunderbolt 4 Cable 40Gbps (1m)", "UGR-TB4-1M", "Cables & Tether", "Thunderbolt 4 / USB4", "Braided", 70, 2023, "Short SSD and dock cable"),
        accessory("cable-matters-usb4", "Cable Matters", "USB4 Cable 40Gbps 240W (0.8m)", "CM-USB4-08", "Cables & Tether", "USB4 40Gbps · 240W", "Braided", 55, 2023, "Reader and SSD cable"),
        accessory("sandisk-usbc-short", "SanDisk", "USB-C Cable 10Gbps (0.3m)", "SDK-USBC-03", "Cables & Tether", "USB-C 3.2 Gen 2", "TPE", 20, 2022, "Short cable for card readers"),
        accessory("tether-airdirect", "Tether Tools", "Air Direct Wireless Tethering System", "TT-AIRD-WL", "Cables & Tether", "Wireless tether", "ABS", 75, 2019, "Wireless tether bridge for supported cameras"),
    ]

    static let extraPowerBanks: [GearCatalogEntry] = [
        powerPack("anker-power-bank-20k", "Anker", "Anker 347 Power Bank (40,000mAh, 140W)", "ANK-A1647", "USB-C PD 3.1", 40000, 144.0, 3.6, 140, 1050, 2024),
        powerPack("ugreen-nexode-20k", "UGREEN", "UGREEN Nexode 20000mAh 100W Power Bank", "UGR-PB-20K100", "USB-C PD 3.0", 20000, 74.0, 3.7, 100, 420, 2023),
        powerPack("baseus-blade-hd", "Baseus", "Baseus Blade HD Power Bank 20000mAh 100W", "BSS-BLADE-20K", "USB-C PD 3.0", 20000, 74.0, 3.7, 100, 460, 2022),
        powerPack("cuktech-30", "CUKTECH", "CUKTECH 30 Power Bank 20000mAh 300W", "CKT-30-20K", "USB-C PD 3.1", 20000, 74.0, 3.7, 300, 560, 2023),
        powerPack("zendure-supertank", "Zendure", "SuperTank Pro 26,800mAh 100W", "ZEN-STPRO", "USB-C PD 3.0", 26800, 99.2, 3.7, 100, 640, 2022),
        powerPack("nitecore-nb20000", "Nitecore", "NB20000 Carbon Fiber Power Bank", "NTC-NB20000", "USB-C PD 3.0", 20000, 74.0, 3.7, 22, 356, 2020),
        powerPack("belkin-boostcharge", "Belkin", "BoostCharge Pro 20K 65W Power Bank", "BLK-BPB002", "USB-C PD 3.0", 20000, 74.0, 3.7, 65, 490, 2023),
        powerPack("mophie-powerstation-xxl", "mophie", "Powerstation Pro XL 20,000mAh", "MOP-PSPXL-20K", "USB-C PD 3.0", 20000, 74.0, 3.7, 65, 480, 2022),
        powerPack("sharge-retro", "Sharge", "Retro 67 Power Bank 20000mAh", "SHG-RETRO67", "USB-C PD 3.0", 20000, 74.0, 3.7, 67, 430, 2023),
    ]

    static let wirelessAudio: [GearCatalogEntry] = [
        audio("dji-mic3", "DJI", "DJI Mic 3 Wireless Kit (2 TX + RX)", "DJI-MIC3-2TX", "Lavalier Mic", "3.5mm / USB-C / Lightning", "Built-in Li-ion", 110, 2025, "Wireless transmitters with 32-bit float"),
        audio("dji-mic2", "DJI", "DJI Mic 2 Wireless Kit (2 TX + RX)", "DJI-MIC2-2TX", "Lavalier Mic", "3.5mm / USB-C / Lightning", "Built-in Li-ion", 100, 2023, "Compact wireless lavalier set"),
        audio("hollyland-lark-max", "Hollyland", "LARK MAX Wireless Kit", "HOL-LARKMAX", "Lavalier Mic", "3.5mm / USB-C", "Built-in Li-ion", 96, 2022, "Clip-on wireless mic with ANC"),
        audio("rode-wireless-pro", "RØDE", "Wireless PRO Kit", "ROD-WPRO", "Lavalier Mic", "3.5mm / USB-C", "Built-in Li-ion", 130, 2023, "32-bit float wireless with timecode"),
        audio("rode-wireless-micro", "RØDE", "Wireless Micro Kit", "ROD-WMICRO", "Lavalier Mic", "USB-C / Lightning", "Built-in Li-ion", 40, 2024, "Tiny single-TX wireless mic"),
        audio("saramonic-blink500", "Saramonic", "Blink500 ProX B2", "SAR-B500PX-B2", "Lavalier Mic", "3.5mm / USB-C", "Built-in Li-ion", 80, 2021, "2.4GHz dual wireless mic set"),
        audio("boya-boyalink", "BOYA", "BOYALINK 2 Wireless Kit", "BOY-LINK2", "Lavalier Mic", "3.5mm / USB-C", "Built-in Li-ion", 75, 2023, "Budget wireless lav kit"),
        audio("sony-ecm-w3", "Sony", "ECM-W3 Wireless Microphone System", "SNY-ECMW3", "Lavalier Mic", "Multi Interface Shoe", "Built-in Li-ion", 70, 2023, "Digital audio interface wireless set"),
        audio("shure-mv88", "Shure", "MV88+ Video Kit", "SHU-MV88PLUS", "Field Recorder", "USB-C / Lightning", "Bus powered", 300, 2018, "Digital stereo condenser mic for iPad and phone"),
        audio("tascam-portacapture-x6", "Tascam", "Portacapture X6", "TAS-PCX6", "Field Recorder", "4× XLR/TRS · USB-C", "4× AA / USB-C", 345, 2021, "32-bit float handheld recorder"),
        audio("sennheiser-hd25", "Sennheiser", "HD 25 Plus Monitoring Headphones", "SEN-HD25P", "Headphones", "3.5mm / 6.3mm", "Wired", 140, 2019, "Closed-back monitoring for trackside audio"),
        audio("sony-mdr7506", "Sony", "MDR-7506 Professional Headphones", "SNY-MDR7506", "Headphones", "3.5mm / 6.3mm", "Wired", 230, 2018, "Industry standard closed-back headphones"),
    ]
}
