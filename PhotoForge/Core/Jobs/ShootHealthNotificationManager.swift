import Foundation
import UserNotifications

/// Small persistent incident journal. Operational history is intentionally not
/// included in app backup snapshots; recovery clears resolved issue keys.
@MainActor
final class ShootHealthAlertJournal {
    private let storageURL: URL
    private var keys: Set<String>

    init(storageURL: URL? = nil) {
        self.storageURL = storageURL ?? FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PhotoForge", isDirectory: true)
            .appendingPathComponent("shoot-health-alerts.json")
        if let data = try? Data(contentsOf: self.storageURL),
           let decoded = try? JSONDecoder().decode(Set<String>.self, from: data) {
            keys = decoded
        } else {
            keys = []
        }
    }

    func contains(_ key: String) -> Bool { keys.contains(key) }

    func record(_ key: String) {
        guard keys.insert(key).inserted else { return }
        persist()
    }

    func remove(where predicate: (String) -> Bool) {
        let before = keys.count
        keys = keys.filter { !predicate($0) }
        if keys.count != before { persist() }
    }

    private func persist() {
        do {
            try FileManager.default.createDirectory(
                at: storageURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try JSONEncoder().encode(keys.sorted())
            try data.write(to: storageURL, options: .atomic)
        } catch {
            AppDiagnostics.recordError("shoot_health.alert_journal_failed", error: error)
        }
    }
}

@MainActor
final class ShootHealthNotificationManager: ShootHealthNotifying {
    static let shared = ShootHealthNotificationManager()

    private let preferences: ShootHealthPreferenceStore
    private let journal: ShootHealthAlertJournal
    private let center: UNUserNotificationCenter

    init(
        preferences: ShootHealthPreferenceStore? = nil,
        journal: ShootHealthAlertJournal? = nil,
        center: UNUserNotificationCenter = .current()
    ) {
        self.preferences = preferences ?? .shared
        self.journal = journal ?? ShootHealthAlertJournal()
        self.center = center
    }

    func notify(_ issue: ShootHealthAlertIssue) {
        guard preferences.preferences.alertsEnabled else { return }
        if issue.kind == .recovered {
            guard journal.contains(issue.key) else { return }
            journal.remove { $0 == issue.key }
            center.removeDeliveredNotifications(withIdentifiers: ["photoforge-health-\(issue.key)"])
            return
        }
        guard !journal.contains(issue.key) else { return }
        journal.record(issue.key)
        JobNotificationManager.shared.requestAuthorizationIfNeeded()

        let content = UNMutableNotificationContent()
        content.title = issue.title
        content.body = issue.message
        content.sound = .default
        content.userInfo = ["shootHealthServerID": issue.serverID.uuidString, "issueKey": issue.key]
        let request = UNNotificationRequest(
            identifier: "photoforge-health-\(issue.key)",
            content: content,
            trigger: nil
        )
        center.add(request)
    }
}
