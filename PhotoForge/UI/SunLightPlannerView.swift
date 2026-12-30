import CoreLocation
import MapKit
import SwiftUI

enum PlannerMapStyleOption: String, CaseIterable, Identifiable, Hashable {
    case hybrid = "Hybrid"
    case imagery = "Satellite"
    case standard = "Standard"

    var id: String { rawValue }

    var mapStyle: MapStyle {
        switch self {
        case .hybrid:
            return .hybrid(elevation: .realistic)
        case .imagery:
            return .imagery(elevation: .realistic)
        case .standard:
            return .standard(elevation: .realistic)
        }
    }
}

struct ShootLocationPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var helper = ShootLocationHelper()

    let title: String
    let initialName: String
    let initialCoordinate: CLLocationCoordinate2D?
    let onSelect: (ShootLocationSelection) -> Void

    @State private var searchText = ""
    @State private var mapResults: [ShootLocationSelection] = []
    @State private var searchError: String?
    @State private var customPinCoordinate: CLLocationCoordinate2D?
    @State private var cameraPosition: MapCameraPosition
    @State private var mapStyleOption: PlannerMapStyleOption = .hybrid

    init(
        title: String = "Choose Shoot / Track Location",
        initialName: String = "",
        initialCoordinate: CLLocationCoordinate2D? = nil,
        onSelect: @escaping (ShootLocationSelection) -> Void
    ) {
        self.title = title
        self.initialName = initialName
        self.initialCoordinate = initialCoordinate
        self.onSelect = onSelect
        _customPinCoordinate = State(initialValue: initialCoordinate)
        if let initialCoordinate {
            _cameraPosition = State(initialValue: .region(MKCoordinateRegion(
                center: initialCoordinate,
                span: MKCoordinateSpan(latitudeDelta: 0.03, longitudeDelta: 0.03)
            )))
        } else {
            _cameraPosition = State(initialValue: .automatic)
        }
    }

    private var matchingCircuits: [RaceCircuitPreset] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return RaceCircuitDatabase.allCircuits }
        return RaceCircuitDatabase.allCircuits.filter { circuit in
            circuit.name.lowercased().contains(query)
                || circuit.shortName.lowercased().contains(query)
                || circuit.country.lowercased().contains(query)
                || circuit.searchAliases.contains { $0.contains(query) }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    MapReader { proxy in
                        Map(position: $cameraPosition) {
                            if let pin = customPinCoordinate {
                                Annotation("Selected Spot", coordinate: pin) {
                                    Image(systemName: "mappin.circle.fill")
                                        .font(.system(size: 28))
                                        .foregroundStyle(Theme.accent)
                                }
                            }
                        }
                        .mapStyle(mapStyleOption.mapStyle)
                        .mapControls {
                            MapCompass()
                            MapScaleView()
                        }
                        .frame(height: 220)
                        .onTapGesture { point in
                            if let coordinate = proxy.convert(point, from: .local) {
                                customPinCoordinate = coordinate
                            }
                        }
                    }
                    .listRowInsets(EdgeInsets())

                    HStack(spacing: 10) {
                        Picker("Map", selection: $mapStyleOption) {
                            ForEach(PlannerMapStyleOption.allCases) { option in
                                Text(option.rawValue).tag(option)
                            }
                        }
                        .pickerStyle(.segmented)
                    }
                    .listRowBackground(Theme.surface)

                    HStack(spacing: 10) {
                        Button {
                            Task {
                                searchError = nil
                                do {
                                    let current = try await helper.requestCurrentLocation()
                                    onSelect(current)
                                    dismiss()
                                } catch {
                                    searchError = error.localizedDescription
                                }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                if helper.isLocating {
                                    ProgressView().controlSize(.small).tint(Theme.accent)
                                } else {
                                    Image(systemName: "location.fill")
                                }
                                Text(helper.isLocating ? "Locating…" : "Use My Location")
                            }
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                        }
                        .disabled(helper.isLocating)

                        Spacer()

                        if let pin = customPinCoordinate {
                            Button("Use Tapped Pin") {
                                let label = initialName.trimmingCharacters(in: .whitespacesAndNewlines)
                                let resolvedName = label.isEmpty ? "Custom Map Pin" : label
                                let tz = SolarLunarCalculator.resolvedTimeZone(identifier: nil, longitude: pin.longitude)
                                onSelect(ShootLocationSelection(
                                    id: "tap-\(pin.latitude)-\(pin.longitude)",
                                    name: resolvedName,
                                    subtitle: String(format: "%.4f, %.4f", pin.latitude, pin.longitude),
                                    latitude: pin.latitude,
                                    longitude: pin.longitude,
                                    timeZoneIdentifier: tz.identifier
                                ))
                                dismiss()
                            }
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .buttonStyle(.borderedProminent)
                            .tint(Theme.accent)
                        }
                    }
                    .listRowBackground(Theme.surface)

                    if let searchError {
                        Text(searchError)
                            .font(.system(size: 12, design: .rounded))
                            .foregroundStyle(Theme.danger)
                            .listRowBackground(Theme.surface)
                    }
                } footer: {
                    Text("Tap anywhere on the map to pin custom coordinates, use GPS, or pick a circuit or Apple Maps search result below.")
                }

                if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Section {
                        Button {
                            runPlaceSearch()
                        } label: {
                            HStack(spacing: 8) {
                                if helper.isSearching {
                                    ProgressView().controlSize(.small).tint(Theme.accent)
                                } else {
                                    Image(systemName: "magnifyingglass")
                                }
                                Text("Search Apple Maps for “\(searchText)”")
                                    .foregroundStyle(Theme.accent)
                            }
                        }
                        .disabled(helper.isSearching)
                        .listRowBackground(Theme.surface)

                        ForEach(mapResults) { place in
                            Button {
                                onSelect(place)
                                dismiss()
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(place.name)
                                        .font(.system(size: 14, weight: .medium, design: .rounded))
                                        .foregroundStyle(Theme.textPrimary)
                                    if !place.subtitle.isEmpty {
                                        Text(place.subtitle)
                                            .font(.system(size: 11, design: .rounded))
                                            .foregroundStyle(Theme.textSecondary)
                                    }
                                }
                            }
                            .listRowBackground(Theme.surface)
                        }
                    } header: {
                        SectionLabel(text: "Apple Maps Search")
                    }
                }

                ForEach(RaceCircuitRegion.allCases) { region in
                    let regionCircuits = matchingCircuits.filter { $0.region == region }
                    if !regionCircuits.isEmpty {
                        Section {
                            ForEach(regionCircuits) { circuit in
                                Button {
                                    onSelect(circuit.locationSelection)
                                    dismiss()
                                } label: {
                                    HStack(spacing: 10) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(circuit.name)
                                                .font(.system(size: 14, weight: .medium, design: .rounded))
                                                .foregroundStyle(Theme.textPrimary)
                                            Text("\(circuit.country) · \(circuit.timeZone.abbreviation() ?? circuit.timeZoneIdentifier)")
                                                .font(.system(size: 11, design: .rounded))
                                                .foregroundStyle(Theme.textSecondary)
                                        }
                                        Spacer()
                                        Image(systemName: "checkmark.circle")
                                            .foregroundStyle(Theme.accent.opacity(0.8))
                                    }
                                }
                                .listRowBackground(Theme.surface)
                            }
                        } header: {
                            SectionLabel(text: region.rawValue)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background { AppAppearanceBackground(appearance: .shared) }
            .searchable(text: $searchText, prompt: "Search 42 race circuits or any place")
            .onSubmit(of: .search) {
                runPlaceSearch()
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private func runPlaceSearch() {
        Task {
            searchError = nil
            do {
                mapResults = try await helper.searchPlaces(query: searchText)
                if let first = mapResults.first {
                    customPinCoordinate = first.coordinate
                    cameraPosition = .region(MKCoordinateRegion(
                        center: first.coordinate,
                        span: MKCoordinateSpan(latitudeDelta: 0.03, longitudeDelta: 0.03)
                    ))
                }
            } catch {
                searchError = error.localizedDescription
            }
        }
    }
}

struct SunLightPlannerSheet: View {
    @Environment(\.dismiss) private var dismiss

    let title: String
    let onSaveLocationAndAim: ((ShootLocationSelection, Double?) -> Void)?

    @State private var locationName: String
    @State private var coordinate: CLLocationCoordinate2D?
    @State private var timeZoneIdentifier: String?
    @State private var dayDate: Date
    @State private var minutesFromMidnight: Int
    @State private var cachedSchedule: DailySolarSchedule?
    @State private var aimEnabled: Bool
    @State private var aimBearingDegrees: Double
    @State private var isPickingAimOnMap = false
    @State private var showLocationPicker = false
    @State private var showTimetable = false
    @State private var mapStyleOption: PlannerMapStyleOption = .hybrid
    @State private var cameraPosition: MapCameraPosition

    init(
        title: String = "Sun & Light Planner",
        initialLocationName: String = "",
        initialCoordinate: CLLocationCoordinate2D? = nil,
        initialTimeZoneID: String? = nil,
        initialDate: Date = Date(),
        initialAimBearing: Double? = nil,
        onSaveLocationAndAim: ((ShootLocationSelection, Double?) -> Void)? = nil
    ) {
        self.title = title
        self.onSaveLocationAndAim = onSaveLocationAndAim
        _locationName = State(initialValue: initialLocationName)
        _coordinate = State(initialValue: initialCoordinate)
        _timeZoneIdentifier = State(initialValue: initialTimeZoneID)
        let tz = initialCoordinate.map {
            SolarLunarCalculator.resolvedTimeZone(identifier: initialTimeZoneID, longitude: $0.longitude)
        } ?? .current
        _dayDate = State(initialValue: SolarLunarCalculator.startOfDay(for: initialDate, in: tz))
        _minutesFromMidnight = State(initialValue: SolarLunarCalculator.minutesFromMidnight(for: initialDate, in: tz))
        _aimEnabled = State(initialValue: initialAimBearing != nil)
        _aimBearingDegrees = State(initialValue: initialAimBearing ?? 90)
        if let initialCoordinate {
            _cameraPosition = State(initialValue: .region(MKCoordinateRegion(
                center: initialCoordinate,
                span: MKCoordinateSpan(latitudeDelta: 0.015, longitudeDelta: 0.015)
            )))
        } else {
            _cameraPosition = State(initialValue: .automatic)
        }
    }

    private var resolvedTimeZone: TimeZone {
        if let coordinate {
            return SolarLunarCalculator.resolvedTimeZone(identifier: timeZoneIdentifier, longitude: coordinate.longitude)
        }
        return TimeZone(identifier: timeZoneIdentifier ?? "") ?? .current
    }

    private var selectedTimestamp: Date {
        SolarLunarCalculator.date(on: dayDate, minutesFromMidnight: minutesFromMidnight, in: resolvedTimeZone)
    }

    private var resolvedScheduleKey: String? {
        guard let coordinate else { return nil }
        let dayBucket = Int(dayDate.timeIntervalSince1970 / 86_400.0)
        return "\(dayBucket)|\(Int((coordinate.latitude * 10_000).rounded()))|\(Int((coordinate.longitude * 10_000).rounded()))|\(resolvedTimeZone.identifier)"
    }

    var body: some View {
        NavigationStack {
            List {
                if let coordinate {
                    let schedule = cachedSchedule ?? SolarLunarCalculator.dailySolarSchedule(for: dayDate, coordinate: coordinate, timeZone: resolvedTimeZone)
                    let sun = SolarLunarCalculator.solarPosition(at: selectedTimestamp, coordinate: coordinate)
                    let lunar = SolarLunarCalculator.lunarSnapshot(at: selectedTimestamp, coordinate: coordinate, timeZone: resolvedTimeZone)
                    let assessment = SolarLunarCalculator.assessLighting(
                        sun: sun,
                        aimBearingDegrees: aimEnabled ? aimBearingDegrees : nil
                    )

                    Section {
                        mapCard(coordinate: coordinate, schedule: schedule, sun: sun)
                            .listRowInsets(EdgeInsets())

                        HStack(spacing: 8) {
                            Picker("Map Style", selection: $mapStyleOption) {
                                ForEach(PlannerMapStyleOption.allCases) { style in
                                    Text(style.rawValue).tag(style)
                                }
                            }
                            .pickerStyle(.segmented)
                        }
                        .listRowBackground(Theme.surface)

                        if isPickingAimOnMap {
                            HStack {
                                Label("Tap map to set camera aim direction", systemImage: "viewfinder")
                                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                                    .foregroundStyle(Theme.accent)
                                Spacer()
                                Button("Cancel") { isPickingAimOnMap = false }
                                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                            }
                            .listRowBackground(Theme.surfaceRaised)
                        }
                    }

                    Section {
                        DatePicker("Shoot date", selection: $dayDate, displayedComponents: .date)
                            .environment(\.timeZone, resolvedTimeZone)
                            .listRowBackground(Theme.surface)

                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Time (\(resolvedTimeZone.abbreviation() ?? resolvedTimeZone.identifier))")
                                    .font(.system(size: 12, weight: .medium, design: .rounded))
                                    .foregroundStyle(Theme.textSecondary)
                                Spacer()
                                Text(formattedTime(selectedTimestamp))
                                    .font(.system(size: 15, weight: .semibold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(Theme.accent)
                            }
                            Slider(
                                value: Binding(
                                    get: { Double(minutesFromMidnight) },
                                    set: { minutesFromMidnight = Int($0.rounded()) }
                                ),
                                in: 0...1439,
                                step: 1
                            )
                            .tint(Theme.accent)
                        }
                        .listRowBackground(Theme.surface)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(schedule.quickJumpEvents) { event in
                                    Button {
                                        minutesFromMidnight = SolarLunarCalculator.minutesFromMidnight(
                                            for: event.date,
                                            in: resolvedTimeZone
                                        )
                                    } label: {
                                        HStack(spacing: 4) {
                                            Image(systemName: event.symbol)
                                            Text("\(event.shortLabel) \(formattedTime(event.date))")
                                        }
                                        .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(Capsule().fill(Theme.surfaceRaised))
                                        .foregroundStyle(Theme.textPrimary)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                        .listRowBackground(Theme.surface)
                    } header: {
                        SectionLabel(text: "Date & Time Scrubber")
                    }

                    Section {
                        Toggle("Analyze camera aim direction", isOn: $aimEnabled)
                            .listRowBackground(Theme.surface)

                        if aimEnabled {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text("Camera Aim Bearing")
                                        .font(.system(size: 12, design: .rounded))
                                        .foregroundStyle(Theme.textSecondary)
                                    Spacer()
                                    Text("\(Int(aimBearingDegrees.rounded()))° \(SolarLunarCalculator.cardinalDirection(for: aimBearingDegrees))")
                                        .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
                                        .foregroundStyle(Theme.accent)
                                }
                                Slider(value: $aimBearingDegrees, in: 0...359, step: 1)
                                    .tint(Theme.accent)
                                Button {
                                    isPickingAimOnMap = true
                                } label: {
                                    Label("Tap Map Toward Subject to Set Aim", systemImage: "scope")
                                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                                        .foregroundStyle(Theme.accent)
                                }
                            }
                            .listRowBackground(Theme.surface)
                        }
                    } header: {
                        SectionLabel(text: "Camera Sightline")
                    }

                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                Image(systemName: assessment.quality.symbol)
                                    .foregroundStyle(color(for: assessment.quality))
                                Text(assessment.headline)
                                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                                    .foregroundStyle(Theme.textPrimary)
                                Spacer()
                                Pill(text: assessment.quality.shortLabel, tone: color(for: assessment.quality))
                            }
                            Text(assessment.detail)
                                .font(.system(size: 12, design: .rounded))
                                .foregroundStyle(Theme.textSecondary)

                            HStack(spacing: 8) {
                                Pill(text: "Az \(Int(sun.azimuthDegrees.rounded()))° \(sun.cardinalAzimuth)", tone: Theme.accent)
                                Pill(text: String(format: "El %.1f°", sun.elevationDegrees))
                                if let shadowFactor = sun.shadowLengthFactor {
                                    Pill(text: String(format: "Shadow %.1f×", shadowFactor))
                                }
                            }
                        }
                        .padding(.vertical, 4)
                        .listRowBackground(Theme.surface)

                        HStack(spacing: 12) {
                            Image(systemName: lunar.phaseSymbol)
                                .font(.system(size: 20))
                                .foregroundStyle(Theme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(lunar.phaseName) · \(lunar.illuminationPercent)% Lit")
                                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                                    .foregroundStyle(Theme.textPrimary)
                                Text(moonDetailText(lunar))
                                    .font(.system(size: 11, design: .rounded))
                                    .foregroundStyle(Theme.textSecondary)
                            }
                        }
                        .listRowBackground(Theme.surface)

                        DisclosureGroup("Full Sun Timetable", isExpanded: $showTimetable) {
                            timetableRow("Civil Dawn (Blue Hour AM)", schedule.civilDawn)
                            timetableRow("Sunrise", schedule.sunrise, extra: schedule.sunriseAzimuthDegrees.map { "Az \(Int($0.rounded()))° \(SolarLunarCalculator.cardinalDirection(for: $0))" })
                            timetableRow("Morning Golden Hour End", schedule.morningGoldenHourEnd)
                            timetableRow("Solar Noon", schedule.solarNoon, extra: String(format: "Max El %.1f°", schedule.solarNoonElevationDegrees))
                            timetableRow("Evening Golden Hour Start", schedule.afternoonGoldenHourStart)
                            timetableRow("Sunset", schedule.sunset, extra: schedule.sunsetAzimuthDegrees.map { "Az \(Int($0.rounded()))° \(SolarLunarCalculator.cardinalDirection(for: $0))" })
                            timetableRow("Civil Dusk (Blue Hour PM)", schedule.civilDusk)
                        }
                        .listRowBackground(Theme.surface)
                    } header: {
                        SectionLabel(text: "Live Lighting & Moon")
                    }
                } else {
                    Section {
                        ContentUnavailableView {
                            Label("No Shoot Location Set", systemImage: "sun.horizon")
                        } description: {
                            Text("Choose a race circuit preset, search Apple Maps, drop a pin, or use your GPS location to calculate sun & moon angles.")
                        }
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Theme.surface)

                        Button {
                            showLocationPicker = true
                        } label: {
                            Label("Choose Shoot Location", systemImage: "mappin.and.ellipse")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        .listRowBackground(Theme.surface)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background { AppAppearanceBackground(appearance: .shared) }
            .navigationTitle(locationName.isEmpty ? title : "\(title) · \(locationName)")
            .navigationBarTitleDisplayMode(.inline)
            .task(id: resolvedScheduleKey) {
                guard let coordinate else {
                    cachedSchedule = nil
                    return
                }
                let day = dayDate
                let tz = resolvedTimeZone
                cachedSchedule = await Task.detached(priority: .utility) {
                    SolarLunarCalculator.dailySolarSchedule(for: day, coordinate: coordinate, timeZone: tz)
                }.value
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showLocationPicker = true
                    } label: {
                        Label("Location", systemImage: "location.magnifyingglass")
                    }
                }
                if let onSaveLocationAndAim, let coordinate {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            let selection = ShootLocationSelection(
                                id: "planner-\(coordinate.latitude)-\(coordinate.longitude)",
                                name: locationName.isEmpty ? "Shoot Location" : locationName,
                                subtitle: resolvedTimeZone.identifier,
                                latitude: coordinate.latitude,
                                longitude: coordinate.longitude,
                                timeZoneIdentifier: resolvedTimeZone.identifier
                            )
                            onSaveLocationAndAim(selection, aimEnabled ? aimBearingDegrees : nil)
                            dismiss()
                        }
                    }
                }
            }
            .sheet(isPresented: $showLocationPicker) {
                ShootLocationPickerSheet(
                    title: "Choose Shoot Location",
                    initialName: locationName,
                    initialCoordinate: coordinate
                ) { selection in
                    locationName = selection.name
                    coordinate = selection.coordinate
                    timeZoneIdentifier = selection.timeZoneIdentifier
                    let tz = SolarLunarCalculator.resolvedTimeZone(identifier: selection.timeZoneIdentifier, longitude: selection.longitude)
                    dayDate = SolarLunarCalculator.startOfDay(for: dayDate, in: tz)
                    cameraPosition = .region(MKCoordinateRegion(
                        center: selection.coordinate,
                        span: MKCoordinateSpan(latitudeDelta: 0.015, longitudeDelta: 0.015)
                    ))
                }
            }
        }
    }

    private func mapCard(
        coordinate: CLLocationCoordinate2D,
        schedule: DailySolarSchedule,
        sun: SolarPosition
    ) -> some View {
        let rayMeters = 600.0
        let sunriseTip = schedule.sunriseAzimuthDegrees.map {
            SolarLunarCalculator.destinationCoordinate(from: coordinate, bearingDegrees: $0, distanceMeters: rayMeters)
        }
        let sunsetTip = schedule.sunsetAzimuthDegrees.map {
            SolarLunarCalculator.destinationCoordinate(from: coordinate, bearingDegrees: $0, distanceMeters: rayMeters)
        }
        let sunTip = SolarLunarCalculator.destinationCoordinate(from: coordinate, bearingDegrees: sun.azimuthDegrees, distanceMeters: rayMeters)
        let shadowTip = SolarLunarCalculator.destinationCoordinate(from: coordinate, bearingDegrees: sun.shadowAzimuthDegrees, distanceMeters: rayMeters * 0.65)
        let aimTip = SolarLunarCalculator.destinationCoordinate(from: coordinate, bearingDegrees: aimBearingDegrees, distanceMeters: rayMeters * 0.75)

        return MapReader { proxy in
            Map(position: $cameraPosition) {
                if let sunriseTip {
                    MapPolyline(coordinates: [coordinate, sunriseTip])
                        .stroke(.orange.opacity(0.85), style: StrokeStyle(lineWidth: 2.5, dash: [6, 4]))
                }
                if let sunsetTip {
                    MapPolyline(coordinates: [coordinate, sunsetTip])
                        .stroke(.pink.opacity(0.85), style: StrokeStyle(lineWidth: 2.5, dash: [6, 4]))
                }
                if sun.elevationDegrees > -6.0 {
                    MapPolyline(coordinates: [coordinate, sunTip])
                        .stroke(.yellow, lineWidth: 3.5)
                    Annotation("Sun", coordinate: sunTip) {
                        Image(systemName: sun.phase.symbol)
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.yellow)
                            .padding(5)
                            .background(.black.opacity(0.7), in: Circle())
                    }
                }
                if sun.elevationDegrees > 0.5 {
                    MapPolyline(coordinates: [coordinate, shadowTip])
                        .stroke(.white.opacity(0.55), style: StrokeStyle(lineWidth: 2, dash: [3, 3]))
                }
                if aimEnabled {
                    MapPolyline(coordinates: [coordinate, aimTip])
                        .stroke(Theme.accent, lineWidth: 3.5)
                    Annotation("Aim", coordinate: aimTip) {
                        Image(systemName: "camera.viewfinder")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(Theme.accent)
                            .padding(5)
                            .background(.black.opacity(0.75), in: Circle())
                    }
                }
                Annotation(locationName.isEmpty ? "Shoot Spot" : locationName, coordinate: coordinate) {
                    Image(systemName: "mappin.circle.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(Theme.accent)
                }
            }
            .mapStyle(mapStyleOption.mapStyle)
            .mapControls {
                MapCompass()
                MapScaleView()
            }
            .frame(height: 300)
            .onTapGesture { point in
                guard isPickingAimOnMap,
                      let tapped = proxy.convert(point, from: .local) else { return }
                aimBearingDegrees = SolarLunarCalculator.initialBearing(from: coordinate, to: tapped)
                aimEnabled = true
                isPickingAimOnMap = false
            }
        }
    }

    private static let timeFormatterLock = NSLock()
    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private func formattedTime(_ date: Date) -> String {
        Self.timeFormatterLock.lock()
        defer { Self.timeFormatterLock.unlock() }
        Self.timeFormatter.timeZone = resolvedTimeZone
        return Self.timeFormatter.string(from: date)
    }

    private func moonDetailText(_ lunar: LunarSnapshot) -> String {
        var parts: [String] = []
        if let rise = lunar.moonrise {
            parts.append("Rise \(formattedTime(rise))")
        }
        if let set = lunar.moonset {
            parts.append("Set \(formattedTime(set))")
        }
        parts.append(String(format: "El %.0f° · Az %d° %@", lunar.elevationDegrees, Int(lunar.azimuthDegrees.rounded()), SolarLunarCalculator.cardinalDirection(for: lunar.azimuthDegrees)))
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func timetableRow(_ label: String, _ date: Date?, extra: String? = nil) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 12, design: .rounded))
                .foregroundStyle(Theme.textPrimary)
            Spacer()
            if let extra {
                Text(extra)
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
            }
            Text(date.map { formattedTime($0) } ?? "—")
                .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(date == nil ? Theme.textSecondary : Theme.accent)
        }
    }

    private func color(for quality: LightingQuality) -> Color {
        switch quality {
        case .threeQuarterFrontlit, .frontlit: return Theme.success
        case .sidelit, .blueHour: return Theme.accent
        case .threeQuarterBacklit, .overhead: return .orange
        case .backlit, .flareRisk: return Theme.danger
        case .night: return Theme.textSecondary
        }
    }
}
