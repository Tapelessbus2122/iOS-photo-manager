import Combine
import Foundation

enum AndroidPreviewRefreshOutcome {
    case success(AndroidPreviewCatalog)
    case failure(Error)
    case suppressed
    case cancelled
}

/// Foreground-only catalog refresh for explicitly enabled Android companions.
/// Image downloads remain the responsibility of AndroidPreviewCache and are
/// driven by visible UI, never by this polling loop.
@MainActor
final class AndroidPreviewAutoRefreshController: ObservableObject {
    static let shared = AndroidPreviewAutoRefreshController()

    typealias CatalogLoader = (ServerProfile) async throws -> AndroidPreviewCatalog

    @Published private(set) var catalogs: [UUID: AndroidPreviewCatalog] = [:]
    @Published private(set) var errors: [UUID: String] = [:]
    @Published private(set) var refreshingServers: Set<UUID> = []

    private let preferences: AndroidPreviewPreferences
    private let loader: CatalogLoader
    private let profilesProvider: () -> [ServerProfile]
    private let automaticInterval: TimeInterval
    private let retryDelay: TimeInterval
    private let now: () -> Date

    private var isApplicationActive = false
    private var isHealthRecoveryManaged = false
    private var automaticTask: Task<Void, Never>?
    private var preferenceObserver: AnyCancellable?
    private var inFlight: Set<UUID> = []
    private var importingServers: Set<UUID> = []
    private var retryAfter: [UUID: Date] = [:]

    init(
        preferences: AndroidPreviewPreferences = .shared,
        automaticInterval: TimeInterval = 15,
        retryDelay: TimeInterval = 60,
        now: @escaping () -> Date = Date.init,
        profilesProvider: (() -> [ServerProfile])? = nil,
        loader: CatalogLoader? = nil
    ) {
        self.preferences = preferences
        self.profilesProvider = profilesProvider ?? { ServerStore.shared.profiles }
        self.automaticInterval = automaticInterval
        self.retryDelay = retryDelay
        self.now = now
        self.loader = loader ?? Self.downloadCatalog
        preferenceObserver = preferences.objectWillChange.sink { [weak self] _ in
            Task { @MainActor [weak self] in
                // objectWillChange is emitted before the new value is assigned.
                await Task.yield()
                self?.reconcileAutomaticLoop()
            }
        }
    }

    func catalog(for profile: ServerProfile) -> AndroidPreviewCatalog? {
        catalogs[profile.id]
    }

    func setApplicationActive(_ active: Bool) {
        guard isApplicationActive != active else { return }
        isApplicationActive = active
        reconcileAutomaticLoop()
    }

    /// Shoot Health owns scheduled checks when recovery is enabled, preventing
    /// the legacy preview loop from consuming the same recovery attempt.
    func setHealthRecoveryManaged(_ managed: Bool) {
        guard isHealthRecoveryManaged != managed else { return }
        isHealthRecoveryManaged = managed
        reconcileAutomaticLoop()
    }

    func setImporting(_ importing: Bool, for profileID: UUID) {
        if importing {
            importingServers.insert(profileID)
        } else {
            importingServers.remove(profileID)
        }
    }

    /// Refreshes one companion. Manual calls bypass retry backoff but never
    /// overlap another catalog read or an active original import.
    @discardableResult
    func refresh(
        profile: ServerProfile,
        manual: Bool = true,
        respectRetryBackoff: Bool = true
    ) async -> AndroidPreviewRefreshOutcome {
        let id = profile.id
        guard !inFlight.contains(id), !importingServers.contains(id) else { return .suppressed }
        if !manual, respectRetryBackoff, let retryDate = retryAfter[id], retryDate > now() { return .suppressed }

        inFlight.insert(id)
        refreshingServers.insert(id)
        defer {
            inFlight.remove(id)
            refreshingServers.remove(id)
        }

        do {
            let catalog = try await loader(profile)
            guard !Task.isCancelled else { return .cancelled }
            if catalogs[id]?.revision != catalog.revision {
                catalogs[id] = catalog
            }
            errors.removeValue(forKey: id)
            retryAfter.removeValue(forKey: id)
            return .success(catalog)
        } catch is CancellationError {
            return .cancelled
        } catch {
            errors[id] = error.localizedDescription
            let backoff = Self.isNonTransientError(error) ? max(retryDelay * 5.0, 300.0) : retryDelay
            retryAfter[id] = now().addingTimeInterval(backoff)
            return .failure(error)
        }
    }

    private static func isNonTransientError(_ error: Error) -> Bool {
        let lower = error.localizedDescription.lowercased()
        return lower.contains("auth")
            || lower.contains("login")
            || lower.contains("password")
            || lower.contains("permission")
            || lower.contains("invalid")
            || lower.contains("parse")
    }

    private var hasEligibleFTPServer: Bool {
        profilesProvider().contains { $0.kind == .ftp && preferences.isServerEnabled($0.id) }
    }

    private func refreshEligibleServers() async {
        guard preferences.isEnabled, !preferences.manualRefreshOnly else { return }
        let profiles = profilesProvider().filter {
            $0.kind == .ftp && preferences.isServerEnabled($0.id)
        }
        for profile in profiles {
            guard !Task.isCancelled, isApplicationActive else { return }
            await refresh(profile: profile, manual: false)
        }
    }

    private func reconcileAutomaticLoop() {
        automaticTask?.cancel()
        automaticTask = nil
        guard isApplicationActive, preferences.isEnabled, !preferences.manualRefreshOnly,
              !isHealthRecoveryManaged, !preferences.enabledServerIDs.isEmpty,
              hasEligibleFTPServer else { return }

        automaticTask = Task { @MainActor [weak self] in
            guard let self else { return }
            while !Task.isCancelled, isApplicationActive,
                  preferences.isEnabled, !preferences.manualRefreshOnly,
                  !preferences.enabledServerIDs.isEmpty,
                  hasEligibleFTPServer {
                await refreshEligibleServers()
                let effectiveInterval: TimeInterval
                if automaticInterval >= 1.0 && ProcessInfo.processInfo.isLowPowerModeEnabled {
                    effectiveInterval = automaticInterval * 2.0
                } else {
                    effectiveInterval = automaticInterval
                }
                do {
                    try await Task.sleep(nanoseconds: UInt64(max(0.01, effectiveInterval) * 1_000_000_000))
                } catch {
                    return
                }
            }
        }
    }

    private static func downloadCatalog(for profile: ServerProfile) async throws -> AndroidPreviewCatalog {
        let provider = ServerStore.shared.provider(for: profile)
        try await provider.connect()
        do {
            return try await AndroidPreviewHub.loadCatalog(provider: provider)
        } catch {
            guard let ftp = provider as? FTPProvider else { throw error }
            try Task.checkCancellation()
            try await ftp.reconnect()
            return try await AndroidPreviewHub.loadCatalog(provider: provider)
        }
    }
}
