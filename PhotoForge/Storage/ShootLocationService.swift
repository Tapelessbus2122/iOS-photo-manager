import CoreLocation
import Foundation
import MapKit

struct ShootLocationSelection: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let subtitle: String
    let latitude: Double
    let longitude: Double
    let timeZoneIdentifier: String?

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

enum ShootLocationError: LocalizedError {
    case locationPermissionDenied
    case locationUnavailable

    var errorDescription: String? {
        switch self {
        case .locationPermissionDenied:
            return "Location access is turned off for PhotoForge. Enable When In Use access in iOS Settings, or pick a circuit/place on the map."
        case .locationUnavailable:
            return "Could not determine your current GPS position."
        }
    }
}

@MainActor
final class ShootLocationHelper: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published private(set) var isSearching = false
    @Published private(set) var isLocating = false

    private let locationManager = CLLocationManager()
    private var authorizationContinuation: CheckedContinuation<CLAuthorizationStatus, Error>?
    private var locationContinuation: CheckedContinuation<CLLocation, Error>?

    private var activeLocationTask: Task<ShootLocationSelection, Error>?

    override init() {
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    func searchPlaces(query: String) async throws -> [ShootLocationSelection] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        isSearching = true
        defer { isSearching = false }

        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = trimmed
        let search = MKLocalSearch(request: request)
        let response = try await withTaskCancellationHandler {
            try await search.start()
        } onCancel: {
            search.cancel()
        }

        return response.mapItems.enumerated().compactMap { index, item in
            let coord = item.placemark.coordinate
            guard (-90...90).contains(coord.latitude), (-180...180).contains(coord.longitude) else {
                return nil
            }
            let title = item.name?.trimmingCharacters(in: .whitespacesAndNewlines)
            let city = item.placemark.locality ?? item.placemark.administrativeArea ?? ""
            let country = item.placemark.country ?? ""
            let subtitle = [city, country].filter { !$0.isEmpty }.joined(separator: ", ")
            let resolvedTitle = (title?.isEmpty == false) ? title! : (subtitle.isEmpty ? "Pinned Location" : subtitle)
            let tzID = item.timeZone?.identifier ?? item.placemark.timeZone?.identifier

            return ShootLocationSelection(
                id: "mk-\(index)-\(coord.latitude)-\(coord.longitude)",
                name: resolvedTitle,
                subtitle: subtitle,
                latitude: coord.latitude,
                longitude: coord.longitude,
                timeZoneIdentifier: tzID
            )
        }
    }

    func requestCurrentLocation() async throws -> ShootLocationSelection {
        if let activeLocationTask {
            return try await activeLocationTask.value
        }

        let task = Task { @MainActor [weak self] () throws -> ShootLocationSelection in
            guard let self else { throw CancellationError() }
            self.isLocating = true
            defer {
                self.isLocating = false
                self.activeLocationTask = nil
            }
            return try await self.performCurrentLocationRequest()
        }
        activeLocationTask = task
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    private func requestAuthorizationStatus() async throws -> CLAuthorizationStatus {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<CLAuthorizationStatus, Error>) in
            if Task.isCancelled {
                continuation.resume(throwing: CancellationError())
                return
            }
            authorizationContinuation = continuation
            locationManager.requestWhenInUseAuthorization()
        }
    }

    private func requestSingleLocation() async throws -> CLLocation {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<CLLocation, Error>) in
            if Task.isCancelled {
                continuation.resume(throwing: CancellationError())
                return
            }
            locationContinuation = continuation
            locationManager.requestLocation()
        }
    }

    private func performCurrentLocationRequest() async throws -> ShootLocationSelection {
        var status = locationManager.authorizationStatus
        if status == .notDetermined {
            status = try await withTaskCancellationHandler {
                try await self.requestAuthorizationStatus()
            } onCancel: {
                Task { @MainActor [weak self] in
                    if let cont = self?.authorizationContinuation {
                        self?.authorizationContinuation = nil
                        cont.resume(throwing: CancellationError())
                    }
                }
            }
        }
        guard status == .authorizedWhenInUse || status == .authorizedAlways else {
            throw ShootLocationError.locationPermissionDenied
        }

        let location: CLLocation = try await withTaskCancellationHandler {
            try await self.requestSingleLocation()
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.locationManager.stopUpdatingLocation()
                if let cont = self?.locationContinuation {
                    self?.locationContinuation = nil
                    cont.resume(throwing: CancellationError())
                }
            }
        }

        var name = "Current Location"
        var subtitle = String(format: "%.4f, %.4f", location.coordinate.latitude, location.coordinate.longitude)
        var tzID: String?

        let geocoder = CLGeocoder()
        let placemark: CLPlacemark? = try? await withTaskCancellationHandler {
            try await geocoder.reverseGeocodeLocation(location).first
        } onCancel: {
            geocoder.cancelGeocode()
        }
        if let placemark {
            let localName = placemark.locality ?? placemark.name
            let admin = [placemark.administrativeArea, placemark.country]
                .compactMap { $0 }
                .joined(separator: ", ")
            if let localName, !localName.isEmpty {
                name = localName
            }
            if !admin.isEmpty {
                subtitle = admin
            }
            tzID = placemark.timeZone?.identifier
        }

        return ShootLocationSelection(
            id: "gps-\(location.coordinate.latitude)-\(location.coordinate.longitude)",
            name: name,
            subtitle: subtitle,
            latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude,
            timeZoneIdentifier: tzID
        )
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            if status != .notDetermined, let cont = authorizationContinuation {
                authorizationContinuation = nil
                cont.resume(returning: status)
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let latest = locations.last else { return }
        Task { @MainActor in
            if let cont = locationContinuation {
                locationContinuation = nil
                cont.resume(returning: latest)
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            if let cont = locationContinuation {
                locationContinuation = nil
                cont.resume(throwing: error)
            }
        }
    }
}
