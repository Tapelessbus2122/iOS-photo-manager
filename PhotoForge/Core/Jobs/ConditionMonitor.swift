import Foundation
import Network
import SwiftUI
import UIKit

struct DeviceConditionSnapshot: Equatable, Sendable {
    var thermalState: ProcessInfo.ThermalState = .nominal
    var batteryLevel: Float = 1.0
    var isCharging: Bool = false
    var isLowPowerMode: Bool = false
    var isExpensiveNetwork: Bool = false
    var isNetworkSatisfied: Bool = true
}

enum JobGuardRailEvaluator {
    static func pauseReason(
        for kind: BackgroundJobKind,
        snapshot: DeviceConditionSnapshot,
        settings: JobGuardRailSettings,
        isBackgrounded: Bool,
        requiresNetworkOverride: Bool? = nil
    ) -> JobPauseReason? {
        if kind.isCPUHeavy {
            if settings.pauseCPUOnSeriousThermal &&
                (snapshot.thermalState == .serious || snapshot.thermalState == .critical) {
                return .thermalSerious
            }
            if settings.pauseCPUOnLowBattery,
               !snapshot.isCharging,
               snapshot.batteryLevel >= 0 {
                let percent = Int((snapshot.batteryLevel * 100).rounded())
                if percent < min(max(settings.lowBatteryThresholdPercent, 5), 50) {
                    return .lowBattery
                }
            }
            if isBackgrounded && settings.pauseCPUOnLowPowerMode && snapshot.isLowPowerMode {
                return .lowPowerMode
            }
        }

        let usesNetwork = requiresNetworkOverride ?? kind.usesNetwork
        if usesNetwork && !settings.allowNetworkTransfersOnCellular && snapshot.isExpensiveNetwork {
            return .cellularDisallowed
        }

        return nil
    }
}

@MainActor
final class ConditionMonitor: ObservableObject {
    static let shared = ConditionMonitor()

    @Published private(set) var snapshot: DeviceConditionSnapshot
    @Published private(set) var isBackgrounded: Bool = false

    private let pathMonitor: NWPathMonitor
    private let pathQueue = DispatchQueue(label: "com.tapelessbus.photoforge.condition-network")
    private var observers: [NSObjectProtocol] = []

    init(startMonitoring: Bool = true) {
        self.pathMonitor = NWPathMonitor()
        self.snapshot = DeviceConditionSnapshot(
            thermalState: ProcessInfo.processInfo.thermalState,
            batteryLevel: 1.0,
            isCharging: false,
            isLowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
            isExpensiveNetwork: false,
            isNetworkSatisfied: true
        )
        if startMonitoring {
            beginMonitoring()
        }
    }

    deinit {
        pathMonitor.cancel()
        for token in observers {
            NotificationCenter.default.removeObserver(token)
        }
    }

    func setScenePhase(_ phase: ScenePhase) {
        let background = (phase == .background)
        isBackgrounded = background
        AppRuntimeState.shared.isBackgrounded = background
        refreshDeviceState()
    }

    func refreshDeviceState() {
        let device = UIDevice.current
        let batteryLevel = device.batteryLevel
        let batteryState = device.batteryState
        let charging = (batteryState == .charging || batteryState == .full)
        snapshot.thermalState = ProcessInfo.processInfo.thermalState
        snapshot.batteryLevel = batteryLevel
        snapshot.isCharging = charging
        snapshot.isLowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    private func beginMonitoring() {
        UIDevice.current.isBatteryMonitoringEnabled = true
        refreshDeviceState()
        AppRuntimeState.shared.isBackgrounded = UIApplication.shared.applicationState == .background
        isBackgrounded = AppRuntimeState.shared.isBackgrounded

        let center = NotificationCenter.default
        let names: [Notification.Name] = [
            ProcessInfo.thermalStateDidChangeNotification,
            Notification.Name.NSProcessInfoPowerStateDidChange,
            UIDevice.batteryLevelDidChangeNotification,
            UIDevice.batteryStateDidChangeNotification,
            UIApplication.didEnterBackgroundNotification,
            UIApplication.willEnterForegroundNotification,
        ]

        for name in names {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                Task { @MainActor in
                    guard let self else { return }
                    if note.name == UIApplication.didEnterBackgroundNotification {
                        self.isBackgrounded = true
                        AppRuntimeState.shared.isBackgrounded = true
                    } else if note.name == UIApplication.willEnterForegroundNotification {
                        self.isBackgrounded = false
                        AppRuntimeState.shared.isBackgrounded = false
                    }
                    self.refreshDeviceState()
                }
            }
            observers.append(token)
        }

        pathMonitor.pathUpdateHandler = { [weak self] path in
            let expensive = path.isExpensive
            let satisfied = (path.status == .satisfied)
            Task { @MainActor in
                self?.snapshot.isExpensiveNetwork = expensive
                self?.snapshot.isNetworkSatisfied = satisfied
            }
        }
        pathMonitor.start(queue: pathQueue)
    }
}
