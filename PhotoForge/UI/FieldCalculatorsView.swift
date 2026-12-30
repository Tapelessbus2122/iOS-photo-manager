import SwiftUI
import UIKit

struct FieldCalculatorsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var gearPlanner: GearPlannerStore
    @ObservedObject private var prefs = FieldCalculatorPreferences.shared

    let checklist: GearPackingList?
    let initialTab: FieldCalculatorTab?
    let initialDistanceMeters: Double?
    let contextTitle: String?

    @State private var didInitialize = false
    @State private var useCustomCamera = false
    @State private var customSensorFormat = "Full-Frame"
    @State private var customMegapixels = 33.0
    @State private var customIBISStops = 5.5

    @State private var useCustomLens = false
    @State private var manualOverride = false

    // Panning state
    @State private var speedKPH = 180.0
    @State private var panningDistanceM = 40.0
    @State private var approachAngleDeg = 90.0

    // Framing state
    @State private var subjectPreset: SubjectPreset = .gt3Car
    @State private var subjectOrientation: SubjectOrientation = .sideProfile
    @State private var frameOrientation: FrameOrientation = .landscape
    @State private var framingDistanceM = 40.0
    @State private var customSubjectWidthM = 4.5
    @State private var customSubjectHeightM = 1.3
    @State private var compareLensB = false
    @State private var comparisonLensID: String?
    @State private var comparisonFocalMM = 70.0

    // DoF state
    @State private var focusDistanceM = 25.0

    // ND & Bulb Timer state
    @State private var baseShutterSeconds = 1.0 / 125.0
    @State private var selectedNDStops: [Int] = [10]
    @State private var extraCustomStops = 0.0
    @State private var evOffset = 0.0
    @State private var timerTargetDate: Date?
    @State private var timerTotalSeconds = 0.0
    @State private var timerRemainingSeconds = 0.0
    @State private var timerRunning = false
    @State private var timerCompletedBanner = false
    @State private var timerTask: Task<Void, Never>?

    // Astro & IBIS state
    @State private var declinationDegrees = 15.0

    init(
        checklist: GearPackingList? = nil,
        initialTab: FieldCalculatorTab? = nil,
        initialDistanceMeters: Double? = nil,
        contextTitle: String? = nil
    ) {
        self.checklist = checklist
        self.initialTab = initialTab
        self.initialDistanceMeters = initialDistanceMeters
        self.contextTitle = contextTitle
    }

    private var cameras: [OpticsKitCamera] {
        FieldOpticsCalculator.collectCameras(
            checklist: checklist,
            inventory: gearPlanner.inventory,
            catalog: gearPlanner.catalogEntries
        )
    }

    private var lenses: [OpticsKitLens] {
        FieldOpticsCalculator.collectLenses(
            checklist: checklist,
            inventory: gearPlanner.inventory,
            catalog: gearPlanner.catalogEntries
        )
    }

    private var activeCamera: OpticsKitCamera? {
        guard !useCustomCamera else { return nil }
        if let id = prefs.selectedCameraID, let exact = cameras.first(where: { $0.id == id }) {
            return exact
        }
        return cameras.first
    }

    private var activeLens: OpticsKitLens? {
        guard !useCustomLens else { return nil }
        if let id = prefs.selectedLensID, let exact = lenses.first(where: { $0.id == id }) {
            return exact
        }
        return lenses.first
    }

    private var activeSensorFormatString: String {
        activeCamera?.sensorFormat ?? customSensorFormat
    }

    private var activeSensor: SensorFormatProfile {
        SensorFormatProfile.resolve(from: activeSensorFormatString, apscCropMode: prefs.apscCropMode)
    }

    private var effectiveMegapixels: Double {
        let baseMP = activeCamera?.megapixels ?? customMegapixels
        return SensorFormatProfile.effectiveMegapixels(
            bodyMegapixels: baseMP,
            sensorFormat: activeSensorFormatString,
            apscCropMode: prefs.apscCropMode
        )
    }

    private var bodyIBISStops: Double {
        activeCamera?.stabilizationStops ?? customIBISStops
    }

    private var lensHasOSS: Bool {
        activeLens?.hasOSS ?? false
    }

    private var effectiveOpticalFocalMM: Double {
        prefs.focalLengthMM * prefs.teleconverter.rawValue
    }

    private var effectiveAperture: Double {
        prefs.aperture * prefs.teleconverter.apertureMultiplier
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    activeKitCard
                    modulePicker
                    moduleContent
                }
                .padding(16)
                .padding(.bottom, 32)
            }
            .background { AppAppearanceBackground(appearance: .shared) }
            .navigationTitle(contextTitle.map { "Calculators · \($0)" } ?? "Field Calculators")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        prefs.unitSystem = prefs.unitSystem == .metric ? .imperial : .metric
                    } label: {
                        Text(prefs.unitSystem.label)
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                    }
                    .accessibilityLabel("Switch measurement units")
                }
            }
        }
        .onAppear {
            initializeIfNeeded()
        }
        .onDisappear {
            stopIdleTimerAndTask()
        }
    }

    // MARK: - Active Kit Card

    private var activeKitCard: some View {
        Card(padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "camera.metering.center.weighted")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.accent)
                    SectionLabel(text: "Active Camera & Lens")
                    Spacer()
                    Toggle("Manual Specs", isOn: $manualOverride)
                        .labelsHidden()
                        .scaleEffect(0.8)
                    Text("Manual")
                        .font(.system(size: 11, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                }

                HStack(spacing: 8) {
                    cameraMenu
                    lensMenu
                }

                if useCustomCamera {
                    customCameraControls
                }

                HStack(spacing: 8) {
                    if SensorFormatProfile.resolve(from: activeSensorFormatString, apscCropMode: false).supportsAPSCMode {
                        Button {
                            prefs.apscCropMode.toggle()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: prefs.apscCropMode ? "crop.rotate" : "viewfinder")
                                Text(prefs.apscCropMode ? "APS-C Crop ON" : "Full Sensor")
                            }
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundStyle(prefs.apscCropMode ? Theme.background : Theme.textPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(prefs.apscCropMode ? Theme.accent : Theme.surfaceRaised, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }

                    Picker("Teleconverter", selection: $prefs.teleconverter) {
                        ForEach(TeleconverterOption.allCases) { option in
                            Text(option.shortLabel).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                focalAndApertureControls

                HStack(spacing: 6) {
                    Pill(
                        text: "\(Int(effectiveOpticalFocalMM.rounded()))mm (\(Int((effectiveOpticalFocalMM * activeSensor.cropFactor).rounded()))mm eq.)",
                        tone: Theme.accent
                    )
                    Pill(text: FieldOpticsCalculator.formatAperture(effectiveAperture), tone: Theme.textPrimary)
                    Pill(text: "\(GearSpecs.formatDecimal(effectiveMegapixels, maxFractionDigits: 1)) MP · \(activeSensor.name)", tone: Theme.textSecondary)
                }
            }
        }
    }

    private var cameraMenu: some View {
        Menu {
            let checklistCameras = cameras.filter { $0.source == .checklist }
            if !checklistCameras.isEmpty {
                Section("Checklist") {
                    ForEach(checklistCameras) { cam in
                        cameraMenuButton(cam)
                    }
                }
            }
            let lockerCameras = cameras.filter { $0.source == .locker }
            if !lockerCameras.isEmpty {
                Section("Gear Locker") {
                    ForEach(lockerCameras) { cam in
                        cameraMenuButton(cam)
                    }
                }
            }
            let dbCameras = cameras.filter { $0.source == .database }
            if !dbCameras.isEmpty {
                Section("Gear Database") {
                    ForEach(dbCameras) { cam in
                        cameraMenuButton(cam)
                    }
                }
            }
            Divider()
            Button {
                useCustomCamera = true
            } label: {
                Label("Custom Sensor / MP", systemImage: "slider.horizontal.3")
            }
        } label: {
            kitMenuLabel(
                icon: "camera.fill",
                title: useCustomCamera ? customSensorFormat : (activeCamera?.name ?? "Custom Camera"),
                subtitle: "\(GearSpecs.formatDecimal(effectiveMegapixels, maxFractionDigits: 1)) MP"
            )
        }
        .frame(maxWidth: .infinity)
    }

    private func cameraMenuButton(_ cam: OpticsKitCamera) -> some View {
        Button {
            useCustomCamera = false
            prefs.selectedCameraID = cam.id
            if !SensorFormatProfile.resolve(from: cam.sensorFormat, apscCropMode: false).supportsAPSCMode {
                prefs.apscCropMode = false
            }
        } label: {
            Text("\(cam.name) (\(GearSpecs.formatDecimal(cam.megapixels, maxFractionDigits: 0)) MP)")
        }
    }

    private var lensMenu: some View {
        Menu {
            let checklistLenses = lenses.filter { $0.source == .checklist }
            if !checklistLenses.isEmpty {
                Section("Checklist") {
                    ForEach(checklistLenses) { lens in
                        lensMenuButton(lens)
                    }
                }
            }
            let lockerLenses = lenses.filter { $0.source == .locker }
            if !lockerLenses.isEmpty {
                Section("Gear Locker") {
                    ForEach(lockerLenses) { lens in
                        lensMenuButton(lens)
                    }
                }
            }
            let dbLenses = lenses.filter { $0.source == .database }
            if !dbLenses.isEmpty {
                Section("Gear Database") {
                    ForEach(dbLenses) { lens in
                        lensMenuButton(lens)
                    }
                }
            }
            Divider()
            Button {
                useCustomLens = true
                manualOverride = true
            } label: {
                Label("Custom Focal & Aperture", systemImage: "slider.horizontal.3")
            }
        } label: {
            kitMenuLabel(
                icon: "camera.aperture",
                title: useCustomLens ? "Custom Lens" : (activeLens?.name ?? "Custom Lens"),
                subtitle: useCustomLens ? "\(Int(prefs.focalLengthMM.rounded()))mm" : (activeLens?.focalSummary ?? "50mm")
            )
        }
        .frame(maxWidth: .infinity)
    }

    private func lensMenuButton(_ lens: OpticsKitLens) -> some View {
        Button {
            useCustomLens = false
            prefs.selectedLensID = lens.id
            snapOptics(to: lens)
        } label: {
            Text("\(lens.name) · \(FieldOpticsCalculator.formatAperture(lens.maxApertureWide))")
        }
    }

    private func kitMenuLabel(icon: String, title: String, subtitle: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 13))
                .foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 10, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 2)
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 10))
                .foregroundStyle(Theme.textSecondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: 10))
    }

    private var customCameraControls: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Custom Body")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
                Picker("Sensor", selection: $customSensorFormat) {
                    Text("Full-Frame").tag("Full-Frame")
                    Text("APS-C").tag("APS-C")
                    Text("Micro Four Thirds").tag("Micro Four Thirds")
                    Text("1-inch").tag("1-inch")
                    Text("Medium Format").tag("Medium Format")
                }
                .labelsHidden()
            }
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("MP: \(Int(customMegapixels.rounded()))")
                        .font(.system(size: 11, design: .rounded).monospacedDigit())
                    Slider(value: $customMegapixels, in: 12...102, step: 1)
                        .tint(Theme.accent)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("IBIS: \(GearSpecs.formatDecimal(customIBISStops, maxFractionDigits: 1)) stops")
                        .font(.system(size: 11, design: .rounded).monospacedDigit())
                    Slider(value: $customIBISStops, in: 0...8, step: 0.5)
                        .tint(Theme.accent)
                }
            }
        }
        .padding(8)
        .background(Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: 8))
    }

    private var focalAndApertureControls: some View {
        let minFocal = (manualOverride || useCustomLens) ? 10.0 : (activeLens?.focalLengthMinMM ?? 10.0)
        let maxFocal = (manualOverride || useCustomLens) ? 1200.0 : (activeLens?.focalLengthMaxMM ?? 600.0)
        let isFixedPrime = !manualOverride && !useCustomLens && (maxFocal - minFocal) < 1.0
        let lensMinAperture = (manualOverride || useCustomLens) ? 0.95 : (activeLens?.minAperture(at: prefs.focalLengthMM) ?? 0.95)
        let sliderMinAperture = min(21.0, lensMinAperture)

        return VStack(spacing: 8) {
            if isFixedPrime {
                HStack {
                    Text("Focal Length (Prime)")
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                    Spacer()
                    Text("\(Int(minFocal.rounded()))mm")
                        .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(Theme.accent)
                }
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("Lens Focal Length")
                            .font(.system(size: 12, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                        Spacer()
                        Text("\(Int(prefs.focalLengthMM.rounded()))mm")
                            .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(Theme.accent)
                    }
                    Slider(
                        value: Binding(
                            get: { min(maxFocal, max(minFocal, prefs.focalLengthMM)) },
                            set: { newFocal in
                                prefs.focalLengthMM = newFocal
                                if !manualOverride, let lens = activeLens {
                                    let allowedWide = lens.minAperture(at: newFocal)
                                    if prefs.aperture < allowedWide {
                                        prefs.aperture = allowedWide
                                    }
                                }
                            }
                        ),
                        in: minFocal...max(minFocal + 1.0, maxFocal),
                        step: 1
                    )
                    .tint(Theme.accent)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text("Lens Aperture")
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                    Spacer()
                    Text(FieldOpticsCalculator.formatAperture(prefs.aperture))
                        .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(Theme.accent)
                }
                Slider(
                    value: Binding(
                        get: { min(22.0, max(sliderMinAperture, prefs.aperture)) },
                        set: { prefs.aperture = $0 }
                    ),
                    in: sliderMinAperture...22.0,
                    step: 0.1
                )
                .tint(Theme.accent)
            }
        }
    }

    // MARK: - Module Strip

    private var modulePicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(FieldCalculatorTab.allCases) { tab in
                    let isSelected = prefs.activeTab == tab
                    Button {
                        prefs.activeTab = tab
                    } label: {
                        Label(tab.title, systemImage: tab.symbol)
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .foregroundStyle(isSelected ? Theme.background : Theme.textPrimary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(isSelected ? Theme.accent : Theme.surface, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private var moduleContent: some View {
        switch prefs.activeTab {
        case .panning:
            panningModule
        case .framing:
            framingModule
        case .dof:
            dofModule
        case .ndTimer:
            ndTimerModule
        case .handheldAstro:
            handheldAstroModule
        }
    }

    // MARK: - 1. Motorsport Panning & Motion Freeze

    private var panningModule: some View {
        let result = FieldOpticsCalculator.calculatePanning(
            speedKPH: speedKPH,
            distanceMeters: panningDistanceM,
            approachAngleDegrees: approachAngleDeg,
            focalLengthMM: effectiveOpticalFocalMM,
            sensor: activeSensor
        )
        let presetSpeedsKPH: [Double] = [80, 140, 200, 280]

        return Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    SectionLabel(text: "Motorsport Panning & Freeze")
                    Spacer()
                    Pill(text: result.difficulty.rawValue, tone: panningColor(for: result.difficulty))
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Vehicle Speed")
                            .font(.system(size: 12, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                        Spacer()
                        Text(prefs.unitSystem.formatSpeed(speedKPH))
                            .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(Theme.accent)
                    }
                    Slider(value: $speedKPH, in: 20...360, step: 5)
                        .tint(Theme.accent)

                    HStack(spacing: 6) {
                        ForEach(presetSpeedsKPH, id: \.self) { kph in
                            Button {
                                speedKPH = kph
                            } label: {
                                Text(prefs.unitSystem.formatSpeed(kph))
                                    .font(.system(size: 11, weight: .medium, design: .rounded).monospacedDigit())
                                    .foregroundStyle(abs(speedKPH - kph) < 3 ? Theme.background : Theme.textPrimary)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 5)
                                    .background(abs(speedKPH - kph) < 3 ? Theme.accent : Theme.surfaceRaised, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                distanceSlider(
                    title: "Trackside Distance",
                    meters: $panningDistanceM,
                    rangeMeters: 3...250
                )

                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("Approach Angle (90° = Broadside)")
                            .font(.system(size: 12, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                        Spacer()
                        Text("\(Int(approachAngleDeg.rounded()))°")
                            .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(Theme.accent)
                    }
                    Slider(value: $approachAngleDeg, in: 15...90, step: 5)
                        .tint(Theme.accent)
                }

                Divider().background(Theme.divider)

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    metricTile(
                        title: "Artistic Slow Blur",
                        value: FieldOpticsCalculator.formatShutterSpeed(result.artisticPanSeconds),
                        note: "Heavy track streak"
                    )
                    metricTile(
                        title: "Sweet Spot Pan",
                        value: FieldOpticsCalculator.formatShutterSpeed(result.sweetSpotPanSeconds),
                        note: "Wheels spin, body sharp",
                        highlighted: true
                    )
                    metricTile(
                        title: "Safe Pan (Keeper %)",
                        value: FieldOpticsCalculator.formatShutterSpeed(result.safePanSeconds),
                        note: "High hit rate"
                    )
                    metricTile(
                        title: "Motion Freeze",
                        value: FieldOpticsCalculator.formatShutterSpeed(result.motionFreezeSeconds),
                        note: "Stops spokes crisp"
                    )
                }

                HStack(spacing: 12) {
                    Label(
                        String(format: "Sweep rate %.0f°/s", result.angularVelocityDegPerSec),
                        systemImage: "arrow.left.and.right"
                    )
                    Spacer()
                    Text("Travel: \(prefs.unitSystem.formatDistance(result.carTravelDuringSweetSpotMeters))")
                        .monospacedDigit()
                }
                .font(.system(size: 11, design: .rounded))
                .foregroundStyle(Theme.textSecondary)
            }
        }
    }

    // MARK: - 2. Subject Framing Simulator

    private var framingModule: some View {
        let dims = subjectPreset.dimensions(
            orientation: subjectOrientation,
            customWidth: customSubjectWidthM,
            customHeight: customSubjectHeightM
        )
        let primary = FieldOpticsCalculator.calculateFraming(
            focalLengthMM: effectiveOpticalFocalMM,
            distanceMeters: framingDistanceM,
            sensor: activeSensor,
            subjectWidthMeters: dims.width,
            subjectHeightMeters: dims.height,
            frameOrientation: frameOrientation
        )
        let comparisonSensor = activeSensor
        let comparisonResult: FramingResult? = compareLensB ? FieldOpticsCalculator.calculateFraming(
            focalLengthMM: comparisonFocalMM * prefs.teleconverter.rawValue,
            distanceMeters: framingDistanceM,
            sensor: comparisonSensor,
            subjectWidthMeters: dims.width,
            subjectHeightMeters: dims.height,
            frameOrientation: frameOrientation
        ) : nil

        return Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    SectionLabel(text: "Subject Framing Simulator")
                    Spacer()
                    Pill(text: primary.verdict.rawValue, tone: framingColor(for: primary.verdict))
                }

                viewfinderPreview(
                    primary: primary,
                    comparison: comparisonResult,
                    subjectWidthM: dims.width,
                    subjectHeightM: dims.height
                )

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(SubjectPreset.allCases) { preset in
                            let selected = subjectPreset == preset
                            Button {
                                subjectPreset = preset
                            } label: {
                                Text(preset.shortLabel)
                                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                                    .foregroundStyle(selected ? Theme.background : Theme.textPrimary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(selected ? Theme.accent : Theme.surfaceRaised, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if subjectPreset == .custom {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Width: \(prefs.unitSystem.formatDistance(customSubjectWidthM))")
                                .font(.system(size: 11, design: .rounded).monospacedDigit())
                            Slider(value: $customSubjectWidthM, in: 0.4...12.0, step: 0.1)
                                .tint(Theme.accent)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Height: \(prefs.unitSystem.formatDistance(customSubjectHeightM))")
                                .font(.system(size: 11, design: .rounded).monospacedDigit())
                            Slider(value: $customSubjectHeightM, in: 0.4...5.0, step: 0.1)
                                .tint(Theme.accent)
                        }
                    }
                }

                HStack(spacing: 8) {
                    if subjectPreset != .custom && subjectPreset != .personFullBody {
                        Picker("Subject Angle", selection: $subjectOrientation) {
                            ForEach(SubjectOrientation.allCases) { item in
                                Text(item.rawValue).tag(item)
                            }
                        }
                        .pickerStyle(.segmented)
                    }
                    Picker("Frame", selection: $frameOrientation) {
                        ForEach(FrameOrientation.allCases) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                distanceSlider(
                    title: "Distance to Subject",
                    meters: $framingDistanceM,
                    rangeMeters: 2...250
                )

                Divider().background(Theme.divider)

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    metricTile(
                        title: "Subject Frame Fill",
                        value: "\(Int(primary.widthFillPercent.rounded()))% W × \(Int(primary.heightFillPercent.rounded()))% H",
                        note: "Primary \(Int(effectiveOpticalFocalMM.rounded()))mm",
                        highlighted: primary.verdict == .ideal
                    )
                    metricTile(
                        title: "Frame Footprint",
                        value: "\(prefs.unitSystem.formatDistance(primary.frameWidthMeters)) × \(prefs.unitSystem.formatDistance(primary.frameHeightMeters))",
                        note: String(format: "FoV %.1f° × %.1f°", primary.horizontalFoVDeg, primary.verticalFoVDeg)
                    )
                }

                Button {
                    let neededRaw = primary.recommendedFocalMMFor70Percent / prefs.teleconverter.rawValue
                    manualOverride = true
                    prefs.focalLengthMM = min(1200.0, max(10.0, neededRaw))
                } label: {
                    Label(
                        "Ideal 70% Fill: \(Int(primary.recommendedFocalMMFor70Percent.rounded()))mm — Apply",
                        systemImage: "wand.and.stars"
                    )
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                }
                .buttonStyle(SecondaryButtonStyle())

                Toggle("Compare Second Focal / Lens B", isOn: $compareLensB)
                    .font(.system(size: 12, weight: .medium, design: .rounded))

                if compareLensB {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Menu {
                                ForEach(lenses) { lens in
                                    Button("\(lens.name) (\(lens.focalSummary))") {
                                        comparisonLensID = lens.id
                                        comparisonFocalMM = lens.isZoom ? lens.focalLengthMaxMM : lens.focalLengthMinMM
                                    }
                                }
                            } label: {
                                Label(
                                    lenses.first(where: { $0.id == comparisonLensID })?.name ?? "Select Lens B",
                                    systemImage: "camera.aperture"
                                )
                                .font(.system(size: 12, weight: .medium, design: .rounded))
                            }
                            Spacer()
                            Text("\(Int((comparisonFocalMM * prefs.teleconverter.rawValue).rounded()))mm")
                                .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                                .foregroundStyle(.cyan)
                        }
                        Slider(value: $comparisonFocalMM, in: 12...800, step: 2)
                            .tint(.cyan)
                        if let comparisonResult {
                            Text("Lens B fills \(Int(comparisonResult.widthFillPercent.rounded()))% W × \(Int(comparisonResult.heightFillPercent.rounded()))% H (\(comparisonResult.verdict.rawValue))")
                                .font(.system(size: 11, design: .rounded))
                                .foregroundStyle(.cyan)
                        }
                    }
                    .padding(10)
                    .background(Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: 10))
                }
            }
        }
    }

    private func viewfinderPreview(
        primary: FramingResult,
        comparison: FramingResult?,
        subjectWidthM: Double,
        subjectHeightM: Double
    ) -> some View {
        let aspectRatio: CGFloat = frameOrientation == .landscape
            ? CGFloat(activeSensor.aspectRatioWidthOverHeight)
            : CGFloat(1.0 / activeSensor.aspectRatioWidthOverHeight)

        return GeometryReader { geo in
            let maxW = max(120, geo.size.width)
            let boxH = min(190.0, maxW / aspectRatio)
            let boxW = boxH * aspectRatio
            let subjFracW = CGFloat(min(1.35, subjectWidthM / max(0.05, primary.frameWidthMeters)))
            let subjFracH = CGFloat(min(1.35, subjectHeightM / max(0.05, primary.frameHeightMeters)))

            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.black.opacity(0.65))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Theme.accent, lineWidth: 2)
                    )

                // Rule of thirds gridlines
                Path { path in
                    path.move(to: CGPoint(x: boxW / 3, y: 0))
                    path.addLine(to: CGPoint(x: boxW / 3, y: boxH))
                    path.move(to: CGPoint(x: 2 * boxW / 3, y: 0))
                    path.addLine(to: CGPoint(x: 2 * boxW / 3, y: boxH))
                    path.move(to: CGPoint(x: 0, y: boxH / 3))
                    path.addLine(to: CGPoint(x: boxW, y: boxH / 3))
                    path.move(to: CGPoint(x: 0, y: 2 * boxH / 3))
                    path.addLine(to: CGPoint(x: boxW, y: 2 * boxH / 3))
                }
                .stroke(Color.white.opacity(0.14), lineWidth: 1)

                // Comparison Lens B relative field of view overlay
                if let comparison {
                    let relW = CGFloat(comparison.frameWidthMeters / max(0.05, primary.frameWidthMeters)) * boxW
                    let relH = CGFloat(comparison.frameHeightMeters / max(0.05, primary.frameHeightMeters)) * boxH
                    RoundedRectangle(cornerRadius: 4)
                        .stroke(.cyan, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                        .frame(width: min(boxW * 0.98, relW), height: min(boxH * 0.98, relH))
                }

                // Scaled Subject Silhouette
                VStack(spacing: 2) {
                    Image(systemName: subjectSymbol(for: subjectPreset))
                        .resizable()
                        .scaledToFit()
                        .foregroundStyle(primary.verdict == .clipped ? Theme.danger : Theme.accent.opacity(0.9))
                }
                .frame(width: max(8, subjFracW * boxW), height: max(8, subjFracH * boxH))
                .background(
                    RoundedRectangle(cornerRadius: 4)
                        .fill((primary.verdict == .clipped ? Theme.danger : Theme.accent).opacity(0.16))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 4)
                        .stroke((primary.verdict == .clipped ? Theme.danger : Theme.accent).opacity(0.8), lineWidth: 1)
                )
            }
            .frame(width: boxW, height: boxH)
            .clipped()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(height: 195)
    }

    private func subjectSymbol(for preset: SubjectPreset) -> String {
        switch preset {
        case .f1Car, .gt3Car, .hypercar, .rallyTouring, .custom:
            return "car.side.fill"
        case .motorcycle:
            return "bicycle"
        case .personFullBody:
            return "figure.stand"
        }
    }

    // MARK: - 3. Depth of Field & Hyperfocal

    private var dofModule: some View {
        let minFocus = activeLens?.minFocusDistanceMeters ?? 0.3
        let clampedFocus = max(minFocus, focusDistanceM)
        let result = FieldOpticsCalculator.calculateDepthOfField(
            focalLengthMM: effectiveOpticalFocalMM,
            aperture: effectiveAperture,
            focusDistanceMeters: clampedFocus,
            sensor: activeSensor,
            megapixels: effectiveMegapixels
        )

        return Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    SectionLabel(text: "Depth of Field & Hyperfocal")
                    Spacer()
                    Pill(
                        text: result.farLimitMeters == nil ? "Sharp to ∞" : "Zone \(prefs.unitSystem.formatDistance(result.totalDepthMeters))",
                        tone: result.farLimitMeters == nil ? Theme.success : Theme.accent
                    )
                }

                distanceSlider(
                    title: "Focus Distance",
                    meters: $focusDistanceM,
                    rangeMeters: max(0.3, minFocus)...150.0
                )

                focusZoneBar(focusMeters: clampedFocus, result: result)

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    metricTile(
                        title: "Near Sharp Limit",
                        value: prefs.unitSystem.formatDistance(result.nearLimitMeters)
                    )
                    metricTile(
                        title: "Far Sharp Limit",
                        value: prefs.unitSystem.formatDistance(result.farLimitMeters),
                        highlighted: result.farLimitMeters == nil
                    )
                    metricTile(
                        title: "Total Depth",
                        value: prefs.unitSystem.formatDistance(result.totalDepthMeters)
                    )
                    metricTile(
                        title: "Hyperfocal Distance",
                        value: prefs.unitSystem.formatDistance(result.hyperfocalMeters),
                        note: "Tap to focus here"
                    )
                }

                HStack(spacing: 8) {
                    Button {
                        focusDistanceM = min(150.0, max(0.3, result.hyperfocalMeters))
                    } label: {
                        Label("Set Focus to Hyperfocal", systemImage: "scope")
                    }
                    .buttonStyle(SecondaryButtonStyle())

                    Spacer()

                    if let inFront = result.inFrontPercent, let behind = result.behindPercent {
                        Text("\(Int(inFront.rounded()))% front / \(Int(behind.rounded()))% back")
                            .font(.system(size: 11, design: .rounded).monospacedDigit())
                            .foregroundStyle(Theme.textSecondary)
                    }
                }

                if result.isDiffractionLimited {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text("Diffraction softening starts above \(FieldOpticsCalculator.formatAperture(result.diffractionStartFStop)) on \(GearSpecs.formatDecimal(effectiveMegapixels, maxFractionDigits: 0)) MP.")
                            .font(.system(size: 11, design: .rounded))
                            .foregroundStyle(Theme.textPrimary)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
                }
            }
        }
    }

    private func focusZoneBar(focusMeters: Double, result: DepthOfFieldResult) -> some View {
        let maxVisual = max(focusMeters * 1.6, result.farLimitMeters ?? focusMeters * 1.5, 1.0)
        let nearFrac = CGFloat(min(1.0, max(0.0, result.nearLimitMeters / maxVisual)))
        let focusFrac = CGFloat(min(1.0, max(0.0, focusMeters / maxVisual)))
        let farFrac = CGFloat(min(1.0, max(nearFrac, (result.farLimitMeters ?? maxVisual) / maxVisual)))

        return VStack(alignment: .leading, spacing: 4) {
            GeometryReader { geo in
                let w = geo.size.width
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Theme.surfaceRaised)
                        .frame(height: 12)
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Theme.accent.opacity(0.45))
                        .frame(width: max(6, (farFrac - nearFrac) * w), height: 12)
                        .offset(x: nearFrac * w)
                    Circle()
                        .fill(Theme.accent)
                        .frame(width: 14, height: 14)
                        .offset(x: max(0, min(w - 14, focusFrac * w - 7)))
                }
            }
            .frame(height: 16)
            HStack {
                Text("Near \(prefs.unitSystem.formatDistance(result.nearLimitMeters))")
                Spacer()
                Text("Focus \(prefs.unitSystem.formatDistance(focusMeters))")
                    .foregroundStyle(Theme.accent)
                Spacer()
                Text("Far \(prefs.unitSystem.formatDistance(result.farLimitMeters))")
            }
            .font(.system(size: 10, design: .rounded).monospacedDigit())
            .foregroundStyle(Theme.textSecondary)
        }
    }

    // MARK: - 4. ND Filter & Live Bulb Timer

    private var ndTimerModule: some View {
        let stackedStops = Double(selectedNDStops.reduce(0, +)) + extraCustomStops
        let result = FieldOpticsCalculator.calculateNDExposure(
            baseShutterSeconds: baseShutterSeconds,
            totalStops: stackedStops,
            evOffset: evOffset
        )

        return Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    SectionLabel(text: "ND Exposure & Bulb Timer")
                    Spacer()
                    Pill(
                        text: result.requiresBulbMode ? "Bulb Mode" : "Camera Shutter",
                        tone: result.requiresBulbMode ? Theme.accent : Theme.success
                    )
                }

                HStack {
                    Text("Base Metered Shutter")
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                    Spacer()
                    Picker("Base Shutter", selection: $baseShutterSeconds) {
                        ForEach(FieldOpticsCalculator.standardShutterSpeeds, id: \.self) { speed in
                            Text(FieldOpticsCalculator.formatShutterSpeed(speed)).tag(speed)
                        }
                    }
                    .labelsHidden()
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Stack ND Filters (Total \(GearSpecs.formatDecimal(stackedStops, maxFractionDigits: 1)) stops)")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 6)], spacing: 6) {
                        ForEach(NDFilterPreset.allCases) { preset in
                            let count = selectedNDStops.filter { $0 == preset.rawValue }.count
                            Button {
                                if let idx = selectedNDStops.firstIndex(of: preset.rawValue) {
                                    selectedNDStops.remove(at: idx)
                                } else {
                                    selectedNDStops.append(preset.rawValue)
                                }
                            } label: {
                                Text(preset.shortLabel)
                                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                                    .foregroundStyle(count > 0 ? Theme.background : Theme.textPrimary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 6)
                                    .frame(maxWidth: .infinity)
                                    .background(count > 0 ? Theme.accent : Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: 8))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                HStack(spacing: 12) {
                    Stepper(value: $extraCustomStops, in: 0...10, step: 0.5) {
                        Text("Custom +\(GearSpecs.formatDecimal(extraCustomStops, maxFractionDigits: 1)) stops")
                            .font(.system(size: 11, design: .rounded).monospacedDigit())
                    }
                }

                HStack(spacing: 12) {
                    Stepper(value: $evOffset, in: -3...3, step: 0.5) {
                        Text("EV Offset: \(evOffset >= 0 ? "+" : "")\(GearSpecs.formatDecimal(evOffset, maxFractionDigits: 1)) EV")
                            .font(.system(size: 11, design: .rounded).monospacedDigit())
                    }
                }

                VStack(spacing: 4) {
                    Text("Equivalent Exposure")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                    Text(result.formattedDuration)
                        .font(.system(size: 30, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(Theme.accent)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: 12))

                // Live Bulb Countdown Timer
                if result.adjustedShutterSeconds >= 2.0 {
                    VStack(alignment: .leading, spacing: 8) {
                        let shownRemaining = timerRunning || timerRemainingSeconds > 0
                            ? timerRemainingSeconds
                            : result.adjustedShutterSeconds
                        let total = timerTotalSeconds > 0 ? timerTotalSeconds : result.adjustedShutterSeconds
                        let progress = total > 0 ? min(1.0, max(0.0, 1.0 - shownRemaining / total)) : 0.0

                        HStack {
                            Text(timerRunning ? "Bulb Countdown Running (Screen Awake)" : (timerCompletedBanner ? "Exposure Complete!" : "Live Bulb Timer Ready"))
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .foregroundStyle(timerCompletedBanner ? Theme.success : Theme.textPrimary)
                            Spacer()
                            Text(FieldOpticsCalculator.formatBulbDuration(shownRemaining))
                                .font(.system(size: 14, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(Theme.accent)
                        }

                        ProgressView(value: progress)
                            .tint(timerCompletedBanner ? Theme.success : Theme.accent)

                        HStack(spacing: 10) {
                            Button {
                                if timerRunning {
                                    pauseTimer()
                                } else {
                                    startTimer(durationSeconds: timerRemainingSeconds > 0 ? timerRemainingSeconds : result.adjustedShutterSeconds, totalSeconds: result.adjustedShutterSeconds)
                                }
                            } label: {
                                Label(timerRunning ? "Pause Timer" : "Start Bulb Timer", systemImage: timerRunning ? "pause.fill" : "play.fill")
                            }
                            .buttonStyle(PrimaryButtonStyle())

                            if timerRunning || timerRemainingSeconds > 0 || timerCompletedBanner {
                                Button("Reset") {
                                    resetTimer()
                                }
                                .buttonStyle(SecondaryButtonStyle())
                            }
                        }
                    }
                }
            }
        }
    }

    private func startTimer(durationSeconds: Double, totalSeconds: Double) {
        timerTask?.cancel()
        timerCompletedBanner = false
        timerTotalSeconds = max(1.0, totalSeconds)
        let target = Date().addingTimeInterval(max(1.0, durationSeconds))
        timerTargetDate = target
        timerRemainingSeconds = durationSeconds
        timerRunning = true
        UIApplication.shared.isIdleTimerDisabled = true

        timerTask = Task {
            while !Task.isCancelled {
                let remaining = target.timeIntervalSinceNow
                if remaining <= 0 {
                    await MainActor.run {
                        timerRemainingSeconds = 0
                        timerRunning = false
                        timerTargetDate = nil
                        timerCompletedBanner = true
                        UIApplication.shared.isIdleTimerDisabled = false
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                    }
                    break
                }
                await MainActor.run {
                    timerRemainingSeconds = remaining
                }
                let step = remaining > 1.0 ? 1.0 : max(0.05, remaining)
                try? await Task.sleep(for: .seconds(step))
            }
        }
    }

    private func pauseTimer() {
        timerTask?.cancel()
        timerTask = nil
        if let target = timerTargetDate {
            timerRemainingSeconds = max(0, target.timeIntervalSinceNow)
        }
        timerRunning = false
        UIApplication.shared.isIdleTimerDisabled = false
    }

    private func resetTimer() {
        timerTask?.cancel()
        timerTask = nil
        timerTargetDate = nil
        timerTotalSeconds = 0
        timerRemainingSeconds = 0
        timerRunning = false
        timerCompletedBanner = false
        UIApplication.shared.isIdleTimerDisabled = false
    }

    private func stopIdleTimerAndTask() {
        timerTask?.cancel()
        timerTask = nil
        timerRunning = false
        UIApplication.shared.isIdleTimerDisabled = false
    }

    // MARK: - 5. Handheld Safe Shutter & Astro NPF

    private var handheldAstroModule: some View {
        let result = FieldOpticsCalculator.calculateHandheldAndAstro(
            focalLengthMM: effectiveOpticalFocalMM,
            aperture: effectiveAperture,
            sensor: activeSensor,
            megapixels: effectiveMegapixels,
            bodyIBISStops: bodyIBISStops,
            lensHasOSS: lensHasOSS,
            declinationDegrees: declinationDegrees
        )

        return Card {
            VStack(alignment: .leading, spacing: 12) {
                SectionLabel(text: "Handheld Safe Shutter & Astro NPF")

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    metricTile(
                        title: "1/f Reciprocal Rule",
                        value: FieldOpticsCalculator.formatShutterSpeed(result.reciprocalHandheldSeconds),
                        note: "No stabilization (\(Int(result.effectiveFocal35MM.rounded()))mm eq.)"
                    )
                    metricTile(
                        title: "With IBIS + OSS",
                        value: FieldOpticsCalculator.formatShutterSpeed(result.stabilizedHandheldSeconds),
                        note: result.effectiveStabilizationStops > 0
                            ? "~\(GearSpecs.formatDecimal(result.effectiveStabilizationStops, maxFractionDigits: 1)) stops stabilization"
                            : "No IBIS / OSS on kit",
                        highlighted: result.effectiveStabilizationStops > 0
                    )
                }

                Divider().background(Theme.divider)

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Star Declination (0° = Milky Way Core)")
                            .font(.system(size: 12, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                        Spacer()
                        Text("\(Int(declinationDegrees.rounded()))°")
                            .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(Theme.accent)
                    }
                    Slider(value: $declinationDegrees, in: 0...60, step: 5)
                        .tint(Theme.accent)
                }

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    metricTile(
                        title: "NPF Rule (Pinpoint)",
                        value: String(format: "%.1fs", result.npfPinpointSeconds),
                        note: String(format: "%.2f µm pixel pitch", result.pixelPitchMicrons),
                        highlighted: true
                    )
                    metricTile(
                        title: "NPF Relaxed / 500 Rule",
                        value: String(format: "%.1fs / %.1fs", result.npfSlightTrailSeconds, result.rule500Seconds),
                        note: "Slight trail vs legacy"
                    )
                }
            }
        }
    }

    // MARK: - Shared UI Helpers

    private func distanceSlider(
        title: String,
        meters: Binding<Double>,
        rangeMeters: ClosedRange<Double>
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
                Text(prefs.unitSystem.formatDistance(meters.wrappedValue))
                    .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(Theme.accent)
            }
            Slider(
                value: Binding(
                    get: { min(rangeMeters.upperBound, max(rangeMeters.lowerBound, meters.wrappedValue)) },
                    set: { meters.wrappedValue = $0 }
                ),
                in: rangeMeters,
                step: meters.wrappedValue < 10 ? 0.5 : 1.0
            )
            .tint(Theme.accent)
        }
    }

    private func metricTile(
        title: String,
        value: String,
        note: String? = nil,
        highlighted: Bool = false
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundStyle(Theme.textSecondary)
            Text(value)
                .font(.system(size: 15, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(highlighted ? Theme.accent : Theme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            if let note {
                Text(note)
                    .font(.system(size: 10, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(highlighted ? Theme.accentSoft : Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: 10))
    }

    private func panningColor(for difficulty: PanningDifficulty) -> Color {
        switch difficulty {
        case .easy: return Theme.success
        case .moderate: return Theme.accent
        case .challenging: return .orange
        case .extreme: return Theme.danger
        }
    }

    private func framingColor(for verdict: FramingVerdict) -> Color {
        switch verdict {
        case .ideal: return Theme.success
        case .environmental, .tight: return Theme.accent
        case .tooWide: return Theme.textSecondary
        case .clipped: return Theme.danger
        }
    }

    private func initializeIfNeeded() {
        guard !didInitialize else { return }
        didInitialize = true

        if let initialTab {
            prefs.activeTab = initialTab
        }
        if let initialDistanceMeters, initialDistanceMeters >= 1.0 {
            panningDistanceM = min(250.0, max(3.0, initialDistanceMeters))
            framingDistanceM = min(250.0, max(2.0, initialDistanceMeters))
            focusDistanceM = min(150.0, max(0.3, initialDistanceMeters))
        }

        if let checklist {
            if let checklistCam = cameras.first(where: { $0.source == .checklist }) {
                if prefs.selectedCameraID != checklistCam.id {
                    prefs.selectedCameraID = checklistCam.id
                }
            }
            if let checklistLens = lenses.first(where: { $0.source == .checklist }) {
                prefs.selectedLensID = checklistLens.id
                snapOptics(to: checklistLens)
            }
        }

        if prefs.selectedCameraID == nil || !cameras.contains(where: { $0.id == prefs.selectedCameraID }) {
            if let preferredCam = cameras.first(where: { $0.source == .locker }) ?? cameras.first {
                prefs.selectedCameraID = preferredCam.id
            }
        }

        if prefs.selectedLensID == nil || !lenses.contains(where: { $0.id == prefs.selectedLensID }) {
            if let preferredLens = lenses.first(where: { $0.source == .locker }) ?? lenses.first {
                prefs.selectedLensID = preferredLens.id
                snapOptics(to: preferredLens)
            }
        } else if let currentLens = activeLens, !manualOverride {
            snapOptics(to: currentLens, preserveExistingFocalIfInsideRange: true)
        }

        if let secondLens = lenses.first(where: { $0.id != prefs.selectedLensID }) {
            comparisonLensID = secondLens.id
            comparisonFocalMM = secondLens.isZoom ? secondLens.focalLengthMaxMM : secondLens.focalLengthMinMM
        }
    }

    private func snapOptics(to lens: OpticsKitLens, preserveExistingFocalIfInsideRange: Bool = false) {
        if preserveExistingFocalIfInsideRange
            && prefs.focalLengthMM >= lens.focalLengthMinMM
            && prefs.focalLengthMM <= lens.focalLengthMaxMM {
            // Keep existing focal length when already inside lens zoom range
        } else {
            prefs.focalLengthMM = lens.isZoom ? (lens.focalLengthMinMM + lens.focalLengthMaxMM) * 0.5 : lens.focalLengthMinMM
        }
        prefs.aperture = lens.minAperture(at: prefs.focalLengthMM)
    }
}
