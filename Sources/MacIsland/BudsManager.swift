import AppKit
import Foundation
import IOBluetooth
import CoreAudio

/// 一只蓝牙耳机（AirPods / Beats）的实时状态
struct BudsStatus {
    let name: String
    let productID: String  // 蓝牙 Product ID（用于区分型号选图标）
    let left: Int?      // 左耳电量（出盒时才有）
    let right: Int?     // 右耳电量（出盒时才有）
    let casePct: Int?   // 充电盒电量（盒常睡眠，可能取不到）
}

/// 识别已连接的 AirPods / Beats 并读取左右耳 / 充电盒电量。
/// 连接态以 IOBluetooth 为权威判定（`isConnected()` + 系统连接/断开通知事件驱动）；
/// 电量无公开 API，仍按设备地址从 `system_profiler SPBluetoothDataType -xml` 解析。
final class BudsManager {

    /// 回调：nil 表示当前没有已连接的耳机；否则为耳机实时状态
    var onUpdate: ((BudsStatus?) -> Void)?

    private var timer: Timer?
    private let queue = DispatchQueue(label: "com.macisland.buds", qos: .utility)
    private var lastStatus: BudsStatus?
    private var observers: [NSObjectProtocol] = []

    func start() {
        let center = NotificationCenter.default
        // 事件驱动：系统上报连接 / 断开时立即刷新，不等下一轮轮询
        observers.append(center.addObserver(
            forName: NSNotification.Name("IOBluetoothDeviceConnected"), object: nil, queue: .main
        ) { [weak self] _ in self?.fetch() })
        observers.append(center.addObserver(
            forName: NSNotification.Name("IOBluetoothDeviceDisconnected"), object: nil, queue: .main
        ) { [weak self] _ in self?.fetch() })

        fetch()
        // 兜底轮询：3 秒一轮，防止个别通知遗漏
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            self?.fetch()
        }
    }

    private func fetch() {
        queue.async { [weak self] in
            guard let self = self else { return }
            let status = self.readConnectedBuds()
            DispatchQueue.main.async {
                self.lastStatus = status
                self.onUpdate?(status)
                Self.log(status == nil ? "fetch: no connected buds"
                    : "fetch: \(status!.name) L=\(String(describing: status!.left)) R=\(String(describing: status!.right)) case=\(String(describing: status!.casePct))")
            }
        }
    }

    /// 权威连接判定：IOBluetooth 已连接、且当前被 Mac 用作音频输出的耳机；取不到返回 nil
    private func connectedHeadsetDevice() -> IOBluetoothDevice? {
        let devs = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []
        for d in devs {
            guard d.isConnected() else { continue }
            let lower = (d.nameOrAddress ?? "").lowercased()
            let isAudio = d.deviceClassMajor == 4   // audio/video 设备
            let byName = lower.contains("airpod") || lower.contains("beats")
            guard isAudio || byName else { continue }
            let btName = d.nameOrAddress ?? "蓝牙耳机"
            // 链路保持但未作为音频输出（耳机在盒中 / 已切走 / 连在手机上）时不常驻上岛
            guard Self.defaultOutputMatchesBuds(name: btName) else { continue }
            return d
        }
        return nil
    }

    /// 读取当前默认音频输出设备：名称与传输类型
    private static func defaultOutputInfo() -> (name: String?, transport: UInt32) {
        var id = AudioObjectID(kAudioObjectUnknown)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id) == noErr,
            id != kAudioObjectUnknown else { return (nil, 0) }

        var name: CFString?
        var na = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceNameCFString,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var ns = UInt32(MemoryLayout<CFString?>.size)
        AudioObjectGetPropertyData(id, &na, 0, nil, &ns, &name)

        var transport: UInt32 = 0
        var ta = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var ts = UInt32(MemoryLayout<UInt32>.size)
        AudioObjectGetPropertyData(id, &ta, 0, nil, &ts, &transport)
        return (name as String?, transport)
    }

    /// 默认输出是否就是这只耳机：蓝牙传输且名称匹配；取不到输出信息时保守放行（避免漏显示）
    private static func defaultOutputMatchesBuds(name: String) -> Bool {
        let info = defaultOutputInfo()
        guard let outName = info.name, !outName.isEmpty else { return true }
        let lower = name.lowercased()
        let outLower = outName.lowercased()
        let isBluetooth = info.transport == kAudioDeviceTransportTypeBluetooth
            || info.transport == kAudioDeviceTransportTypeBluetoothLE
        let same = lower == outLower || lower.contains(outLower) || outLower.contains(lower)
        return isBluetooth && same
    }

    private func readConnectedBuds() -> BudsStatus? {
        guard let dev = connectedHeadsetDevice() else { return nil }
        let btAddr = Self.normalized(dev.addressString)
        let btName = dev.nameOrAddress ?? "蓝牙耳机"
        let battery = readBattery(addr: btAddr)
        return BudsStatus(name: btName, productID: battery.pid,
                          left: battery.left, right: battery.right, casePct: battery.casePct)
    }

    /// 归一化蓝牙地址：大写、去掉 `-` `:` 与空格，便于跨来源匹配
    private static func normalized(_ addr: String?) -> String {
        guard let addr = addr else { return "" }
        return addr.uppercased().replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: ":", with: "").replacingOccurrences(of: " ", with: "")
    }

    /// 从 system_profiler XML 按地址取电量；取不到电量时各字段为 nil
    private func readBattery(addr: String) -> (pid: String, left: Int?, right: Int?, casePct: Int?) {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        task.arguments = ["SPBluetoothDataType", "-xml"]
        let out = Pipe()
        task.standardOutput = out
        task.standardError = Pipe()
        do {
            try task.run()
            let data = out.fileHandleForReading.readDataToEndOfFile()
            task.waitUntilExit()
            guard !data.isEmpty,
                  let plist = try? PropertyListSerialization.propertyList(
                    from: data, options: [], format: nil) as? [[String: Any]],
                  let items = plist.first?["_items"] as? [[String: Any]],
                  let panel = items.first
            else { return ("", nil, nil, nil) }

            let connected = panel["device_connected"] as? [[String: [String: Any]]] ?? []
            for dev in connected {
                guard let (_, info) = dev.first else { continue }
                let devAddr = Self.normalized(info["device_address"] as? String)
                if addr.isEmpty || devAddr == addr {
                    let left = Self.parsePercent(info["device_batteryLevelLeft"])
                    let right = Self.parsePercent(info["device_batteryLevelRight"])
                    let casePct = Self.parsePercent(info["device_batteryLevelCase"])
                        ?? Self.parsePercent(info["device_batteryLevel"])
                    let pid = (info["device_productID"] as? String) ?? ""
                    return (pid, left, right, casePct)
                }
            }
            return ("", nil, nil, nil)
        } catch {
            return ("", nil, nil, nil)
        }
    }

    /// 识别耳机并组装状态；非耳机返回 nil（自测保留入口）
    static func makeStatus(name: String, info: [String: Any]) -> BudsStatus? {
        let minorType = (info["device_minorType"] as? String) ?? ""
        let vendor = (info["device_vendorID"] as? String) ?? ""
        let lower = name.lowercased()
        let isHeadset = minorType == "Headphones" || minorType == "Headset"
        let isAppleBuds = vendor == "0x004C" && (lower.contains("airpod") || lower.contains("beats"))
        let byName = lower.contains("airpod") || lower.contains("beats")
        guard isHeadset || isAppleBuds || byName else { return nil }

        let left = parsePercent(info["device_batteryLevelLeft"])
        let right = parsePercent(info["device_batteryLevelRight"])
        let casePct = parsePercent(info["device_batteryLevelCase"])
            ?? parsePercent(info["device_batteryLevel"])
        let pid = (info["device_productID"] as? String) ?? ""
        return BudsStatus(name: name, productID: pid, left: left, right: right, casePct: casePct)
    }

    /// 电量值形如 "95 %" / "95%"，也可能是 NSNumber；统一解析成 0-100 的整数
    static func parsePercent(_ value: Any?) -> Int? {
        guard let v = value else { return nil }
        if let s = v as? String {
            let digits = s.filter { $0.isNumber }
            guard let n = Int(digits) else { return nil }
            return n
        }
        if let n = v as? NSNumber {
            let x = n.intValue
            return x >= 0 && x <= 100 ? x : nil
        }
        return nil
    }

    private static func log(_ msg: String) {
        let line = "\(Date()): \(msg)\n"
        guard let data = line.data(using: .utf8) else { return }
        let url = URL(fileURLWithPath: "/tmp/macisland_buds.log")
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(data); h.closeFile()
        } else { try? data.write(to: url) }
    }
}
