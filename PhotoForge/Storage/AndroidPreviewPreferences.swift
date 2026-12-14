import Combine
import Foundation

@MainActor
final class AndroidPreviewPreferences: ObservableObject {
    static let shared = AndroidPreviewPreferences()

    private enum Keys {
        static let isEnabled = "photoforge.androidPreview.isEnabled"
        static let enabledServerIDs = "photoforge.androidPreview.enabledServerIDs"
        static let manualRefreshOnly = "photoforge.androidPreview.manualRefreshOnly"
    }

    private let defaults: UserDefaults

    @Published var isEnabled: Bool {
        didSet { defaults.set(isEnabled, forKey: Keys.isEnabled) }
    }

    @Published var manualRefreshOnly: Bool {
        didSet { defaults.set(manualRefreshOnly, forKey: Keys.manualRefreshOnly) }
    }

    @Published private(set) var enabledServerIDs: Set<UUID>

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isEnabled = defaults.object(forKey: Keys.isEnabled) as? Bool ?? false
        manualRefreshOnly = defaults.object(forKey: Keys.manualRefreshOnly) as? Bool ?? false
        let identifiers = defaults.stringArray(forKey: Keys.enabledServerIDs) ?? []
        enabledServerIDs = Set(identifiers.compactMap(UUID.init(uuidString:)))
    }

    func isServerEnabled(_ serverID: UUID) -> Bool {
        enabledServerIDs.contains(serverID)
    }

    func setServerEnabled(_ enabled: Bool, _ serverID: UUID) {
        if enabled {
            enabledServerIDs.insert(serverID)
        } else {
            enabledServerIDs.remove(serverID)
        }
        defaults.set(
            enabledServerIDs.map(\.uuidString).sorted(),
            forKey: Keys.enabledServerIDs
        )
    }

    func isPreviewEnabled(for serverID: UUID) -> Bool {
        isEnabled && isServerEnabled(serverID)
    }
}
