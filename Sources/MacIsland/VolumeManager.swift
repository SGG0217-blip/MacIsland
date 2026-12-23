import AppKit
import CoreAudio
import Foundation

/// 监听默认输出设备的音量/静音变化（CoreAudio，公开框架，macOS 13 可用）。
/// 参考 Boring Notch 的 VolumeManager，精简为只读回调；岛上作为瞬时音量 HUD 展示。
final class VolumeManager {

    /// 回调：音量 0-1、是否静音
    var onUpdate: ((Double, Bool) -> Void)?

    private func deviceID() -> AudioObjectID {
        var id = kAudioObjectUnknown
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id)
        return id
    }

    private func readScalar(_ id: AudioObjectID, _ element: UInt32) -> Float32? {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: element)
        guard AudioObjectHasProperty(id, &addr) else { return nil }
        var size = UInt32(MemoryLayout<Float32>.size)
        var vol = Float32(0)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &vol) == noErr else { return nil }
        return vol
    }

    private static let elements: [UInt32] = [kAudioObjectPropertyElementMain, 1, 2, 3, 4]

    private func readVolume() -> Float32? {
        let id = deviceID()
        guard id != kAudioObjectUnknown else { return nil }
        var vols: [Float32] = []
        for el in Self.elements {
            if let v = readScalar(id, el) { vols.append(v) }
        }
        return vols.isEmpty ? nil : vols.reduce(0, +) / Float32(vols.count)
    }

    /// 返回 nil 表示读不到该属性，调用方应沿用上次值；避免单次抖动翻转静音图标
    private func readMuted(_ id: AudioObjectID) -> Bool? {
        var trueCount = 0
        var falseCount = 0
        for el in Self.elements {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: el)
            guard AudioObjectHasProperty(id, &addr) else { continue }
            var size = UInt32(MemoryLayout<UInt32>.size)
            var muted: UInt32 = 0
            guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &muted) == noErr else { continue }
            if muted != 0 { trueCount += 1 } else { falseCount += 1 }
        }
        if trueCount == 0 && falseCount == 0 { return nil }
        return trueCount >= falseCount
    }

    private var lastMuted: Bool?
    private var currentDevice: AudioObjectID = kAudioObjectUnknown

    private func fetch() {
        let id = deviceID()
        guard id != kAudioObjectUnknown else {
            Self.volLog("fetch: no default output device")
            return
        }
        let vol = readVolume() ?? 0
        let muted = readMuted(id) ?? lastMuted ?? false
        lastMuted = muted
        Self.volLog("fetch id=\(id) vol=\(String(format: "%.2f", vol)) muted=\(muted)")
        DispatchQueue.main.async { [weak self] in
            self?.onUpdate?(Double(vol), muted)
        }
    }

    private static func volLog(_ msg: String) {
        let line = "\(Date()): \(msg)\n"
        guard let data = line.data(using: .utf8) else { return }
        let url = URL(fileURLWithPath: "/tmp/macisland_vol.log")
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(data); h.closeFile()
        } else { try? data.write(to: url) }
    }

    func start() {
        // 监听默认输出设备切换（常驻，挂在系统对象上）
        var devAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &devAddr, nil) { [weak self] _, _ in
            self?.onDefaultDeviceChanged()
        }

        currentDevice = deviceID()
        attachDevice(currentDevice)
        fetch()
    }

    /// 默认输出设备发生切换：若设备 id 变了，为新设备重新挂载音量/静音监听
    private func onDefaultDeviceChanged() {
        let id = deviceID()
        if id != currentDevice {
            currentDevice = id
            attachDevice(id)
        }
        fetch()
    }

    /// 为指定输出设备挂载各声道的音量 scalar 与静音监听
    private func attachDevice(_ id: AudioObjectID) {
        guard id != kAudioObjectUnknown else { return }
        for el in Self.elements {
            var volAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: el)
            if AudioObjectHasProperty(id, &volAddr) {
                AudioObjectAddPropertyListenerBlock(id, &volAddr, nil) { [weak self] _, _ in self?.fetch() }
            }
            var muteAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: el)
            if AudioObjectHasProperty(id, &muteAddr) {
                AudioObjectAddPropertyListenerBlock(id, &muteAddr, nil) { [weak self] _, _ in self?.fetch() }
            }
        }
    }
}
