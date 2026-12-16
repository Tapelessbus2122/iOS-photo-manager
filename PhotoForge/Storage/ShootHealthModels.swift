import Combine
import Foundation

struct ShootHealthPreferences: Codable, Equatable, Sendable {
    var alertsEnabled: Bool = true
    var autoRecoveryEnabled: Bool = true
    var inactivityAlertsEnabled: Bool = false
    var inactivityIntervalSeconds: TimeInterval = 300
    var failureThreshold: Int = 3
    var maximumAutomaticAttempts: Int = 5

    init(
        alertsEnabled: Bool = true,
        autoRecoveryEnabled: Bool = true,
        inactivityAlertsEnabled: Bool = false,
        inactivityIntervalSeconds: TimeInterval = 300,
        failureThreshold: Int = 3,
        maximumAutomaticAttempts: Int = 5
    ) {
        self.alertsEnabled = alertsEnabled
        self.autoRecoveryEnabled = autoRecoveryEnabled
        self.inactivityAlertsEnabled = inactivityAlertsEnabled
        self.inactivityIntervalSeconds = max(120, inactivityIntervalSeconds)
        self.failureThreshold = max(1, failureThreshold)
        self.maximumAutomaticAttempts = max(1, maximumAutomaticAttempts)
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            alertsEnabled: try container.decodeIfPresent(Bool.self, forKey: .alertsEnabled) ?? true,
            autoRecoveryEnabled: try container.decodeIfPresent(Bool.self, forKey: .autoRecoveryEnabled) ?? true,
            inactivityAlertsEnabled: try container.decodeIfPresent(Bool.self, forKey: .inactivityAlertsEnabled) ?? false,
            inactivityIntervalSeconds: try container.decodeIfPresent(TimeInterval.self, forKey: .inactivityIntervalSeconds) ?? 300,
            failureThreshold: try container.decodeIfPresent(Int.self, forKey: .failureThreshold) ?? 3,
            maximumAutomaticAttempts: try container.decodeIfPresent(Int.self, forKey: .maximumAutomaticAttempts) ?? 5
        )
    }
}

@MainActor
final class ShootHealthPreferenceStore: ObservableObject {
    static let shared = ShootHealthPreferenceStore()
    private static let key = "photoforge.shootHealth.preferences"
    private let defaults: UserDefaults

    @Published var preferences: ShootHealthPreferences {
        didSet {
            if let data = try? JSONEncoder().encode(preferences) {
                defaults.set(data, forKey: Self.key)
            }
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode(ShootHealthPreferences.self, from: data) {
            preferences = saved
        } else {
            preferences = ShootHealthPreferences()
        }
    }
}

enum ShootHealthState: String, Equatable, Sendable {
    case disabled
    case backgrounded
    case idle
    case checking
    case healthy
    case retryScheduled
    case needsAttention
    case recovering
}

enum ShootHealthFailureKind: Equatable, Sendable {
    case transient(String)
    case attention(String)
}

struct FTPResponseError: LocalizedError {
    let code: Int
    let response: String
    let operation: String

    var errorDescription: String? {
        "\(operation) failed (\(code)): \(response)"
    }
}

enum ShootHealthErrorClassifier {
    static func classify(_ error: Error) -> ShootHealthFailureKind {
        if let ftp = error as? FTPResponseError {
            if [421, 425, 426, 450, 451].contains(ftp.code) {
                return .transient(ftp.errorDescription ?? ftp.response)
            }
            return .attention(ftp.errorDescription ?? ftp.response)
        }
        if error is CancellationError {
            return .transient("Cancelled")
        }
        if let remote = error as? RemoteError {
            switch remote {
            case .connection(let message):
                return .transient(message)
            case .notFound(let path):
                return .attention("The requested original is no longer available: \(path)")
            case .unsupported(let feature):
                return .attention("This server does not support \(feature).")
            case .protocolError(let message):
                let upper = message.uppercased()
                let transientCodes = ["421", "425", "426", "450", "451"]
                if transientCodes.contains(where: { upper.contains("(\($0))") || upper.contains(" \($0) ") }) {
                    return .transient(message)
                }
                let lower = message.lowercased()
                let transientMarkers = [
                    "connection", "network", "timed out", "timeout", "offline",
                    "unreachable", "reset", "socket", "eof", "closed"
                ]
                if transientMarkers.contains(where: { lower.contains($0) }) {
                    return .transient(message)
                }
                if upper.contains("530") || upper.contains("AUTH") || upper.contains("TLS") || upper.contains("PERMISSION") {
                    return .attention(message)
                }
                return .attention(message)
            }
        }
        if error is AndroidPreviewCatalogError {
            return .attention(error.localizedDescription)
        }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            switch nsError.code {
            case NSURLErrorNotConnectedToInternet,
                 NSURLErrorNetworkConnectionLost,
                 NSURLErrorTimedOut,
                 NSURLErrorCannotConnectToHost,
                 NSURLErrorCannotFindHost,
                 NSURLErrorDNSLookupFailed,
                 NSURLErrorDataNotAllowed:
                return .transient(error.localizedDescription)
            default:
                break
            }
        }
        return .attention(error.localizedDescription)
    }
}

struct PhotoBridgeOriginalReference: Codable, Equatable, Hashable, Sendable {
    let path: String
    let name: String
    let size: Int64
    let modifiedMilliseconds: Int64

    init(item: RemoteItem) {
        path = item.path
        name = item.name
        size = item.size
        modifiedMilliseconds = PhotoBridgeManifest.modifiedMilliseconds(for: item.modified)
    }

    init(path: String, name: String, size: Int64, modifiedMilliseconds: Int64) {
        self.path = path
        self.name = name
        self.size = size
        self.modifiedMilliseconds = modifiedMilliseconds
    }

    var photoID: String {
        AndroidPreviewHub.photoID(
            relativePath: String(path.dropFirst()),
            size: size,
            modifiedMilliseconds: modifiedMilliseconds
        )
    }

    var item: RemoteItem {
        RemoteItem(
            name: name,
            path: path,
            isDirectory: false,
            size: size,
            modified: Date(timeIntervalSince1970: Double(modifiedMilliseconds) / 1_000)
        )
    }
}

enum AndroidBridgeOperation: Codable, Equatable, Sendable {
    case downloadOriginals([PhotoBridgeOriginalReference])
    case publishReceipt
}

struct AndroidBridgePayload: Codable, Equatable, Sendable {
    let serverID: UUID
    let operation: AndroidBridgeOperation
}

struct ShootHealthServerSnapshot: Equatable, Sendable {
    var state: ShootHealthState = .idle
    var consecutiveFailures = 0
    var automaticAttempts = 0
    var lastError: String?
    var lastSuccessfulCheck: Date?
    var lastCatalogRevision: String?
    var knownOriginalIDs: Set<String> = []
    var nextAttemptAt: Date?
    var quietSince: Date?
    var lastInactivityAlertKey: String?
    var isDismissedByUser = false
}

struct ShootHealthAlertIssue: Equatable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable {
        case outage
        case inactivity
        case recovered
    }

    let key: String
    let kind: Kind
    let serverID: UUID
    let title: String
    let message: String
}

@MainActor
protocol ShootHealthNotifying: AnyObject {
    func notify(_ issue: ShootHealthAlertIssue)
}

struct AndroidBridgeEnqueueResult: Equatable, Sendable {
    let jobIDs: [UUID]
    let skippedOriginals: Int
}
