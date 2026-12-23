import SwiftUI
import Combine

/// 灵动岛当前展示的场景
enum Scene: String, CaseIterable {
    case idle, music, timer, call, charge, buds, record, notification, volume, brightness, calendar, webcam
}

/// 一条日历日程
struct CalEvent: Identifiable {
    let id: String
    let title: String
    let start: Date
    let end: Date
}

final class IslandModel: ObservableObject {

    // MARK: 全局状态
    @Published var scene: Scene = .idle
    @Published var expanded = false

    // MARK: 音乐
    @Published var musicTitle = "Demo Track"
    @Published var musicArtist = "Demo Artist"
    @Published var musicAlbum = ""
    @Published var musicCur = 72
    @Published var musicDur = 213
    @Published var playing = true
    @Published var musicArtwork: NSImage?
    @Published var musicBundle = ""

    // MARK: 计时器（本地自包含；macOS 时钟 App 未开放公开 API/脚本字典，无法与系统时钟双向同步）
    @Published var remain = 300
    @Published var timerRunning = true

    // MARK: 来电
    @Published var callName = "Demo Caller"
    @Published var callAccepted = false

    // MARK: 电池（真实系统电量，由 BatteryManager 驱动）
    @Published var chargePct: Int = 0
    @Published var isCharging = false
    @Published var pluggedIn = false
    @Published var timeToFull = 0

    // MARK: 录音（演示计时）
    @Published var recordSec = 48

    // MARK: 通知
    @Published var notifApp = "信息"
    @Published var notifTitle = "Demo Notification"
    @Published var notifBody = "This is a demo notification body."
    @Published var notifBundle = ""

    // MARK: 音量 HUD（CoreAudio 驱动，瞬时弹出后自动缩回）
    @Published var volumePct: Double = 0
    @Published var isMuted = false
    @Published var volumeVisible = false

    // MARK: 亮度 HUD（IOKit 驱动，瞬时弹出后自动缩回）
    @Published var brightnessPct: Double = 0

    // MARK: 日历
    @Published var calendarItems: [CalEvent] = []

    // MARK: 摄像头
    @Published var webcamOn = false

    // MARK: 耳机（AirPods / Beats，由 BudsManager 驱动）
    @Published var budsName = "AirPods Pro"
    @Published var budsProductID = ""
    @Published var budsLeft: Int?
    @Published var budsRight: Int?
    @Published var budsCasePct: Int?

    private var iconCache = [String: NSImage]()
    private var timer: Timer?
    private var notifTimer: Timer?
    private var volumeHideTask: Task<Void, Never>?
    private var lastVolumePct: Double = -1
    private var brightnessHideTask: Task<Void, Never>?
    private var lastBrightnessPct: Double = -1
    private var chargeHideTask: Task<Void, Never>?
    private var lastCharging = false
    private var lastPluggedIn = false
    // 耳机：本次连接会话内已短暂展示过并缩回，不再被轮询拉回；断开后重置
    private var budsDismissed = false
    private var budsHideTask: Task<Void, Never>?

    /// 媒体控制命令回调（由 AppDelegate 接到 NowPlayingReader）
    var onMusicCommand: ((NowPlayingReader.Command) -> Void)?
    func musicCommand(_ command: NowPlayingReader.Command) {
        Self.modelLog("musicCommand=\(command.rawValue)")
        onMusicCommand?(command)
    }

    init() {
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.tick()
        }
    }

    private func tick() {
        // 仅驱动真实在跑的倒计时；演示假数据不再每秒自增，避免整岛不必要重绘造成卡顿
        if timerRunning && remain > 0 {
            remain -= 1
            if remain == 0 { timerRunning = false }
        }
    }

    /// 演示锁定：调试启动进入的场景不被 Now Playing 空轮询清空/抢占
    var demoLocked = false
    private var musicIdleTask: Task<Void, Never>?

    /// 接入系统 Now Playing：有内容上岛音乐；无内容延迟一段宽限后再回待机，避免间隙抖动
    func applyNowPlaying(_ info: NowPlayingInfo?) {
        guard let info = info else {
            Self.modelLog("apply nil, scene=\(scene.rawValue) demo=\(demoLocked)")
            guard !demoLocked else { return }
            // 空回调不立即缩回，宽限 4 秒；期间有新播放信息就取消
            musicIdleTask?.cancel()
            musicIdleTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(4))
                guard let self = self, !Task.isCancelled else { return }
                if self.scene == .music {
                    self.scene = .idle
                    self.expanded = false
                }
            }
            return
        }
        musicIdleTask?.cancel()
        Self.modelLog("apply \(info.title) scene=\(scene.rawValue) expanded=\(expanded)")
        musicTitle = info.title
        musicArtist = info.artist
        musicAlbum = info.album
        musicDur = info.duration > 0 ? Int(info.duration) : musicDur
        musicCur = Int(info.elapsed)
        playing = info.rate > 0.5
        musicArtwork = info.artwork
        musicBundle = info.bundle

        // 通知、来电、音量、亮度为高优先级场景，播放信息只缓存、不抢占画面
        let highPriority: Set<Scene> = [.notification, .call, .volume, .brightness]
        if !highPriority.contains(scene) {
            if scene != .music {
                scene = .music
                expanded = false // 上岛默认紧凑小胶囊，点击再展开
            }
        }
    }

    /// 接入蓝牙耳机（AirPods / Beats）：刚连接时短暂展示左右耳 / 盒电量，数秒后自动缩回待机；
    /// 本次连接会话内不再常驻，断开重连后再弹一次。通知 / 来电 / 音量等高优场景耳机不抢占。
    func applyBuds(_ status: BudsStatus?) {
        guard let status = status else {
            budsDismissed = false
            budsHideTask?.cancel()
            if scene == .buds {
                scene = .idle
                expanded = false
            }
            return
        }
        budsName = status.name
        budsProductID = status.productID
        budsLeft = status.left
        budsRight = status.right
        budsCasePct = status.casePct
        // 本次会话已展示过，不再被后续轮询拉回
        guard !budsDismissed else { return }
        // 不抢占音乐 / 通知 / 来电 / 音量等高优场景；仅在待机或已在耳机岛时进入
        if scene == .idle || scene == .buds {
            if scene != .buds {
                scene = .buds
                expanded = false // 上岛默认紧凑小胶囊，点击再展开
                scheduleBudsHide()
            }
        }
    }

    /// 耳机电量卡片短暂展示 4 秒后自动缩回待机
    private func scheduleBudsHide() {
        budsHideTask?.cancel()
        budsHideTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled else { return }
            guard let self = self else { return }
            if self.scene == .buds {
                self.scene = .idle
                self.expanded = false
            }
            self.budsDismissed = true
        }
    }

    /// 接入真实电池状态：开始充电 / 插上电源时瞬时弹出充电岛，1.5 秒后自动缩回；拔电或停止充电立即退出
    func applyBattery(pct: Int, charging: Bool, pluggedIn: Bool, timeToFull: Int) {
        let first = lastCharging == false && lastPluggedIn == false && chargePct == 0
        chargePct = pct
        isCharging = charging
        self.pluggedIn = pluggedIn
        self.timeToFull = timeToFull

        // 拔电或停止充电：若当前停在充电岛，立即回到待机
        if scene == .charge && (!pluggedIn || !charging) {
            chargeHideTask?.cancel()
            scene = .idle
            expanded = false
        }

        // 首帧只缓存基线，不弹 HUD
        if first { lastCharging = charging; lastPluggedIn = pluggedIn; return }

        let beganCharging = !lastCharging && charging
        let plugged = !lastPluggedIn && pluggedIn
        lastCharging = charging
        lastPluggedIn = pluggedIn

        guard beganCharging || plugged else { return }
        // 不抢占通知 / 来电等高优先级场景
        guard scene != .notification && scene != .call else { return }

        scene = .charge
        expanded = false
        chargeHideTask?.cancel()
        chargeHideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard let self = self, !Task.isCancelled else { return }
            if self.scene == .charge {
                self.scene = .idle
                self.expanded = false
            }
        }
    }

    /// 接入音量/静音状态：仅在音量/静音发生变化时瞬时弹出音量 HUD，1.2 秒后自动缩回待机
    func applyVolume(pct: Double, muted: Bool) {
        let first = lastVolumePct < 0
        let oldPct = volumePct
        let oldMuted = isMuted
        lastVolumePct = pct
        volumePct = pct
        isMuted = muted
        if first { return } // 首帧只缓存基线，不弹 HUD
        guard abs(pct - oldPct) > 0.001 || muted != oldMuted else { return }
        guard scene != .notification && scene != .call else { return }
        volumeVisible = true
        scene = .volume
        expanded = false
        volumeHideTask?.cancel()
        volumeHideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.2))
            guard let self = self, !Task.isCancelled else { return }
            if self.scene == .volume {
                self.scene = .idle
                self.volumeVisible = false
            }
        }
    }

    /// 接入亮度状态：仅在亮度变化时瞬时弹出亮度 HUD，1.2 秒后自动缩回待机
    func applyBrightness(pct: Double) {
        let first = lastBrightnessPct < 0
        let oldPct = brightnessPct
        lastBrightnessPct = pct
        brightnessPct = pct
        if first { return } // 首帧只缓存基线，不弹 HUD
        guard abs(pct - oldPct) > 0.005 else { return }
        guard scene != .notification && scene != .call && scene != .volume else { return }
        scene = .brightness
        expanded = false
        brightnessHideTask?.cancel()
        brightnessHideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.2))
            guard let self = self, !Task.isCancelled else { return }
            if self.scene == .brightness {
                self.scene = .idle
            }
        }
    }

    /// 接入今日日历日程
    func applyCalendar(_ items: [CalEvent]) {
        calendarItems = items
    }

    private var lastToggleTime: TimeInterval = 0

    /// 展开岛（idle 待机态不展开）
    func open() {
        guard scene != .idle else { return }
        Self.modelLog("open expanded=\(expanded) -> true")
        expanded = true
    }

    /// 收缩岛
    func close() {
        Self.modelLog("close expanded=\(expanded) -> false")
        expanded = false
    }

    /// 点击胶囊空白处切换展开/收缩；加防抖避免一次点击被识别两次导致来回翻转
    func toggleExpand() {
        let now = Date().timeIntervalSince1970
        guard now - lastToggleTime > 0.3 else {
            Self.modelLog("toggle debounce ignored")
            return
        }
        lastToggleTime = now
        if expanded { close() } else { open() }
    }

    /// 用真实通知内容上岛，4 秒后自动缩回待机
    func showNotice(src: String, bundle: String, title: String, body: String) {
        notifApp = src
        notifBundle = bundle
        notifTitle = title
        notifBody = body
        scene = .notification
        expanded = true
        armAutoHide()
    }

    /// 取 bundle 对应 App 图标（带缓存），取不到返回 nil 由界面回退占位
    func noticeIcon() -> NSImage? {
        guard !notifBundle.isEmpty else { Self.iconLog("empty bundle"); return nil }
        if let cached = iconCache[notifBundle] { return cached }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: notifBundle) else {
            Self.iconLog("nil url: \(notifBundle)"); return nil
        }
        let img = NSWorkspace.shared.icon(forFile: url.path)
        Self.iconLog("\(notifBundle) -> \(url.path) size=\(img.size)")
        iconCache[notifBundle] = img
        return img
    }

    private static func iconLog(_ msg: String) {
        let line = "\(Date()): \(msg)\n"
        guard let data = line.data(using: .utf8) else { return }
        let url = URL(fileURLWithPath: "/tmp/macisland_icon.log")
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(data); h.closeFile()
        } else { try? data.write(to: url) }
    }

    /// 演示用：填一条默认通知
    func simulateNotification() {
        showNotice(src: "Messages", bundle: "com.apple.MobileSMS", title: "Demo Notification", body: "This is a demo notification body.")
    }

    /// 启动一个 5 分钟倒计时并上岛展开
    func startTimer() {
        remain = 300
        timerRunning = true
        scene = .timer
        expanded = true
    }

    private func armAutoHide() {
        notifTimer?.invalidate()
        notifTimer = Timer.scheduledTimer(withTimeInterval: 4, repeats: false) { [weak self] _ in
            guard let self = self, self.scene == .notification else { return }
            self.scene = .idle
            self.expanded = false
        }
    }

    // MARK: 场景目标尺寸（宽 / 高）
    func size(for scene: Scene, expanded: Bool) -> CGSize {
        switch scene {
        case .idle:
            return expanded ? CGSize(width: 380, height: 120) : CGSize(width: 64, height: 38)
        case .music:
            return expanded ? CGSize(width: 420, height: 168) : CGSize(width: 280, height: 38)
        case .timer:
            return expanded ? CGSize(width: 380, height: 150) : CGSize(width: 250, height: 38)
        case .call:
            return expanded ? CGSize(width: 400, height: 130) : CGSize(width: 250, height: 38)
        case .charge:
            return expanded ? CGSize(width: 380, height: 130) : CGSize(width: 280, height: 38)
        case .buds:
            return expanded ? CGSize(width: 380, height: 130) : CGSize(width: 280, height: 38)
        case .record:
            return expanded ? CGSize(width: 380, height: 130) : CGSize(width: 250, height: 38)
        case .notification:
            return expanded ? CGSize(width: 380, height: 130) : CGSize(width: 280, height: 38)
        case .volume:
            return CGSize(width: 300, height: 38)
        case .brightness:
            return CGSize(width: 300, height: 38)
        case .calendar:
            return expanded ? CGSize(width: 380, height: 150) : CGSize(width: 250, height: 38)
        case .webcam:
            return expanded ? CGSize(width: 380, height: 240) : CGSize(width: 250, height: 38)
        }
    }

    func fmt(_ s: Int) -> String {
        String(format: "%02d:%02d", s / 60, s % 60)
    }

    private static func modelLog(_ msg: String) {
        let line = "\(Date()): \(msg)\n"
        guard let data = line.data(using: .utf8) else { return }
        let url = URL(fileURLWithPath: "/tmp/macisland_model.log")
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(data); h.closeFile()
        } else { try? data.write(to: url) }
    }
}
