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
    private var conditionWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]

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
        let backgroundChanged = (isBackgrounded != background)
        if backgroundChanged {
            isBackgrounded = background
        }
        AppRuntimeState.shared.isBackgrounded = background
        refreshDeviceState()
        if backgroundChanged {
            notifyConditionWaiters()
        }
    }

    func refreshDeviceState() {
        let device = UIDevice.current
        let batteryLevel = device.batteryLevel
        let batteryState = device.batteryState
        let charging = (batteryState == .charging || batteryState == .full)
        var next = snapshot
        next.thermalState = ProcessInfo.processInfo.thermalState
        next.batteryLevel = batteryLevel
        next.isCharging = charging
        next.isLowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        if next != snapshot {
            snapshot = next
            notifyConditionWaiters()
        }
    }

    func waitForConditionChange() async {
        guard !Task.isCancelled else { return }
        let id = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                if Task.isCancelled {
                    continuation.resume()
                    return
                }
                conditionWaiters[id] = continuation
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.cancelConditionWaiter(id)
            }
        }
    }

    private func notifyConditionWaiters() {
        guard !conditionWaiters.isEmpty else { return }
        let waiters = Array(conditionWaiters.values)
        conditionWaiters.removeAll()
        for waiter in waiters {
            waiter.resume()
        }
    }

    private func cancelConditionWaiter(_ id: UUID) {
        if let waiter = conditionWaiters.removeValue(forKey: id) {
            waiter.resume()
        }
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
                MainActor.assumeIsolated {
                    guard let self else { return }
                    var backgroundChanged = false
                    if note.name == UIApplication.didEnterBackgroundNotification {
                        if !self.isBackgrounded {
                            self.isBackgrounded = true
                            backgroundChanged = true
                        }
                        AppRuntimeState.shared.isBackgrounded = true
                        if self.conditionWaiters.isEmpty {
                            UIDevice.current.isBatteryMonitoringEnabled = false
                        }
                    } else if note.name == UIApplication.willEnterForegroundNotification {
                        UIDevice.current.isBatteryMonitoringEnabled = true
                        if self.isBackgrounded {
                            self.isBackgrounded = false
                            backgroundChanged = true
                        }
                        AppRuntimeState.shared.isBackgrounded = false
                    }
                    self.refreshDeviceState()
                    if backgroundChanged {
                        self.notifyConditionWaiters()
                    }
                }
            }
            observers.append(token)
        }

        pathMonitor.pathUpdateHandler = { [weak self] path in
            let expensive = path.isExpensive
            let satisfied = (path.status == .satisfied)
            Task { @MainActor in
                guard let self else { return }
                var next = self.snapshot
                next.isExpensiveNetwork = expensive
                next.isNetworkSatisfied = satisfied
                if next != self.snapshot {
                    self.snapshot = next
                    self.notifyConditionWaiters()
                }
            }
        }
        pathMonitor.start(queue: pathQueue)
    }
}
