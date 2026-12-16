import SwiftUI
import Foundation
import IOKit.ps
import MacroAPI





@MainActor
@LogFunctions(.Widgets([.batteryModel]))
final class BatteryModel: ObservableObject {
    static let shared = BatteryModel()

    @Published var percentage: Int = 0
    @Published var isCharging: Bool = false
    @Published var isLowPowerMode: Bool = false

    nonisolated(unsafe) private var powerSourceLoop: CFRunLoopSource?
    nonisolated(unsafe) private var powerModeObserver: NSObjectProtocol?

    private init() {
        update()
        setupPowerNotifications()
        setupLowPowerModeObserver()
    }

    deinit {
        if let loop = powerSourceLoop {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), loop, .defaultMode)
        }
        if let powerModeObserver {
            NotificationCenter.default.removeObserver(powerModeObserver)
        }
    }

    private func setupPowerNotifications() {
        powerSourceLoop = IOPSNotificationCreateRunLoopSource({ _ in
            guard let model = BatteryModel.shared as BatteryModel? else { return }
            Task { @MainActor in
                model.update()
            }
        }, nil).takeRetainedValue()
        
        if let powerSourceLoop {
            CFRunLoopAddSource(CFRunLoopGetCurrent(), powerSourceLoop, .defaultMode)
        }
    }
    
    private func setupLowPowerModeObserver() {
        powerModeObserver = NotificationCenter.default.addObserver(
            forName: Notification.Name.NSProcessInfoPowerStateDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.updateLowPowerMode()
            }
        }
    }

    func update() {
        info("Updating battery state")
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef],
              let source = sources.first,
              let info = IOPSGetPowerSourceDescription(snapshot, source)?.takeUnretainedValue() as? [String: Any]
        else { return }
        
        updateLowPowerMode()

        if let capacity = info[kIOPSCurrentCapacityKey] as? Int, percentage != capacity {
            percentage = capacity
        }
        
        if let state = info[kIOPSPowerSourceStateKey] as? String {
            let charging = state == kIOPSACPowerValue
            if isCharging != charging {
                isCharging = charging
            }
        }
        
    }

    private func updateLowPowerMode() {
        let enabled = ProcessInfo.processInfo.isLowPowerModeEnabled
        if isLowPowerMode != enabled {
            isLowPowerMode = enabled
        }
    }
}
