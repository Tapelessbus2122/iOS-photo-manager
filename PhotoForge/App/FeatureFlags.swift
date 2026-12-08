import Foundation

@MainActor
final class FeatureFlags: ObservableObject {
    static let shared = FeatureFlags()

    private enum Keys {
        static let backgroundJobs = "photoforge.flag.backgroundJobs"
        static let workflows = "photoforge.flag.workflows"
        static let graphWorkflowEditor = "photoforge.flag.graphWorkflowEditor"
        static let ftpLiveIngest = "photoforge.flag.ftpLiveIngest"
        static let catalogSync = "photoforge.flag.catalogSync"
        static let videoSupport = "photoforge.flag.videoSupport"
    }

    nonisolated static var isVideoSupportEnabled: Bool {
        UserDefaults.standard.object(forKey: Keys.videoSupport) as? Bool ?? true
    }

    private let defaults: UserDefaults

    @Published var backgroundJobsEnabled: Bool {
        didSet { defaults.set(backgroundJobsEnabled, forKey: Keys.backgroundJobs) }
    }
    @Published var workflowsEnabled: Bool {
        didSet { defaults.set(workflowsEnabled, forKey: Keys.workflows) }
    }
    @Published var graphWorkflowEditorEnabled: Bool {
        didSet { defaults.set(graphWorkflowEditorEnabled, forKey: Keys.graphWorkflowEditor) }
    }
    @Published var ftpLiveIngestEnabled: Bool {
        didSet { defaults.set(ftpLiveIngestEnabled, forKey: Keys.ftpLiveIngest) }
    }
    @Published var catalogSyncEnabled: Bool {
        didSet { defaults.set(catalogSyncEnabled, forKey: Keys.catalogSync) }
    }
    @Published var videoSupportEnabled: Bool {
        didSet { defaults.set(videoSupportEnabled, forKey: Keys.videoSupport) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.backgroundJobsEnabled = defaults.object(forKey: Keys.backgroundJobs) as? Bool ?? true
        self.workflowsEnabled = defaults.object(forKey: Keys.workflows) as? Bool ?? true
        self.graphWorkflowEditorEnabled = defaults.object(forKey: Keys.graphWorkflowEditor) as? Bool ?? true
        self.ftpLiveIngestEnabled = defaults.object(forKey: Keys.ftpLiveIngest) as? Bool ?? true
        self.catalogSyncEnabled = defaults.object(forKey: Keys.catalogSync) as? Bool ?? true
        self.videoSupportEnabled = defaults.object(forKey: Keys.videoSupport) as? Bool ?? true
    }

    func resetAllToDefaults() {
        backgroundJobsEnabled = true
        workflowsEnabled = true
        graphWorkflowEditorEnabled = true
        ftpLiveIngestEnabled = true
        catalogSyncEnabled = true
        videoSupportEnabled = true
    }
}
