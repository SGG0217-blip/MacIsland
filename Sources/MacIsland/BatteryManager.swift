import AppKit
import Foundation
import IOKit.ps

/// 读取并监听本机真实电池/充电状态（IOKit Power Sources，公开框架，macOS 13 可用）。
/// 参考 Boring Notch 的 BatteryActivityManager，精简为单回调。
final class BatteryManager {

    /// 回调：电量百分比(0-100)、是否真实充电中、是否接电源、预计充满分钟数（0=未知）
    var onUpdate: ((Int, Bool, Bool, Int) -> Void)?

    private var runLoopSource: CFRunLoopSource?

    init() {
        startMonitoring()
        notify()
    }

    /// 主动拉取一次当前电池状态（在回调接线后调用，建立首帧基线）
    func refresh() { notify() }

    private func startMonitoring() {
        guard let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context = context else { return }
            let manager = Unmanaged<BatteryManager>.fromOpaque(context).takeUnretainedValue()
            manager.notify()
        }, Unmanaged.passUnretained(self).toOpaque())?.takeRetainedValue() else { return }
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .defaultMode)
    }

    private func notify() {
        let info = readBattery()
        DispatchQueue.main.async { [weak self] in
            self?.onUpdate?(info.pct, info.charging, info.pluggedIn, info.timeToFull)
        }
    }

    private struct BatterySnapshot {
        let pct: Int
        let charging: Bool
        let pluggedIn: Bool
        let timeToFull: Int
    }

    private func readBattery() -> BatterySnapshot {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef],
              let source = sources.first,
              let desc = IOPSGetPowerSourceDescription(snapshot, source)?.takeUnretainedValue() as? [String: Any]
        else {
            return BatterySnapshot(pct: 0, charging: false, pluggedIn: false, timeToFull: 0)
        }

        let pct = (desc[kIOPSCurrentCapacityKey] as? Float).map { Int($0.rounded()) } ?? 0
        let charging = (desc["Is Charging"] as? Bool) ?? false
        let powerState = (desc[kIOPSPowerSourceStateKey] as? String) ?? ""
        let pluggedIn = powerState == kIOPSACPowerValue
        let timeToFull = (desc[kIOPSTimeToFullChargeKey] as? Int) ?? 0
        return BatterySnapshot(pct: pct, charging: charging, pluggedIn: pluggedIn, timeToFull: timeToFull)
    }

    deinit {
        if let source = runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetCurrent(), source, .defaultMode) }
    }
}
