import AppKit
import SwiftUI
import Combine

/// 固定最大窗口尺寸（各展开态包围盒）。岛在窗口内部做弹簧形变，窗口位置启动后不再移动，避免点击后跳位。
enum IslandLayout {
    static let width: CGFloat = 420
    static let height: CGFloat = 240
    static let topInset: CGFloat = 8
}

/// 透明外围鼠标穿透容器：只有胶囊矩形内的区域响应点击，其余区域穿透到桌面。
final class PassthroughView: NSView {
    /// 窗口坐标系下的胶囊命中矩形（原点在左下）
    var islandRect: CGRect = .zero

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard islandRect.contains(point) else { return nil }
        return super.hitTest(point)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {

    var panel: NSPanel!
    let model = IslandModel()
    private let dbReader = NotifDBReader()
    private let nowPlaying = NowPlayingReader()
    private let battery = BatteryManager()
    private let volume = VolumeManager()
    private let brightness = BrightnessManager()
    private let calendar = CalendarManager()
    private let buds = BudsManager()
    private let banner = BannerController.shared
    private var statusItem: NSStatusItem?
    private var islandOnlyItem: NSMenuItem?
    private var container: PassthroughView!
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 调试：open --args <scene> 可直接打开指定展开场景
        let args = ProcessInfo.processInfo.arguments.dropFirst()
        if let first = args.first, let s = Scene(rawValue: first) {
            model.demoLocked = true
            if s == .notification {
                model.simulateNotification()
            } else {
                model.scene = s
                model.expanded = true
                if s == .webcam {
                    WebcamManager.shared.start()
                }
            }
        }

        setupPanel()
        setupStatusItem()

        // 仅更新穿透命中矩形，不移动窗口
        model.$scene
            .combineLatest(model.$expanded)
            .sink { [weak self] _, _ in self?.updateIslandRect() }
            .store(in: &cancellables)
        updateIslandRect()

        // 默认只进岛：关闭桌面原生横幅，通知只由灵动岛显示（菜单栏菜单可随时还原）
        if !banner.islandOnly {
            banner.enableIslandOnly()
        }

        // 本地通知库直读：新通知上岛（不依赖横幅显示与 AX 授权）
        dbReader.onNew = { [weak self] notice in
            self?.model.showNotice(src: notice.src, bundle: notice.bundle, title: notice.title, body: notice.body)
        }
        dbReader.start()

        nowPlaying.onUpdate = { [weak self] info in
            self?.model.applyNowPlaying(info)
        }
        // 控制按钮：上一曲/下一曲/播放暂停 转发给当前播放器（QQ音乐不响应属播放器限制，Apple音乐/Spotify 可响应）
        model.onMusicCommand = { [weak self] cmd in
            self?.nowPlaying.send(cmd)
        }
        nowPlaying.start()

        // 真实电池/充电状态上岛
        battery.onUpdate = { [weak self] pct, charging, pluggedIn, full in
            self?.model.applyBattery(pct: pct, charging: charging, pluggedIn: pluggedIn, timeToFull: full)
        }
        battery.refresh()

        // 音量/静音变化瞬时上岛
        volume.onUpdate = { [weak self] pct, muted in
            self?.model.applyVolume(pct: pct, muted: muted)
        }
        volume.start()

        // 屏幕亮度变化瞬时上岛（IOKit 读取内屏亮度）
        brightness.onUpdate = { [weak self] pct in
            self?.model.applyBrightness(pct: pct)
        }
        brightness.start()

        // 蓝牙耳机（AirPods / Beats）连接与电量上岛
        buds.onUpdate = { [weak self] status in
            self?.model.applyBuds(status)
        }
        buds.start()

        // 今日日历日程（需日历授权）
        calendar.onUpdate = { [weak self] items in
            self?.model.applyCalendar(items)
        }
        calendar.start()
    }

    // MARK: 悬浮置顶窗口（固定尺寸、全透明、不抢焦点）
    private func setupPanel() {
        let host = NSHostingController(rootView: IslandView(model: model))
        host.view.wantsLayer = true
        host.view.layer?.backgroundColor = NSColor.clear.cgColor

        container = PassthroughView()
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.clear.cgColor
        host.view.frame = container.bounds
        host.view.autoresizingMask = [.width, .height]
        container.addSubview(host.view)

        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: IslandLayout.width, height: IslandLayout.height),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = container
        panel.isMovableByWindowBackground = false

        // 启动时定位一次，之后窗口不再移动；以主屏菜单栏为基准，不跟随活动窗口
        let screen = NSScreen.screens.first(where: { $0.frame.origin.x == 0 && $0.frame.origin.y == 0 })
            ?? NSScreen.main!
        let f = screen.visibleFrame
        panel.setFrameOrigin(NSPoint(
            x: f.midX - IslandLayout.width / 2,
            y: f.maxY - IslandLayout.height - IslandLayout.topInset
        ))
        panel.orderFrontRegardless()
    }

    /// 依据当前胶囊尺寸，更新窗口内的点击命中矩形（顶部对齐、水平居中）。
    private func updateIslandRect() {
        let s = model.size(for: model.scene, expanded: model.expanded)
        container.islandRect = CGRect(
            x: (IslandLayout.width - s.width) / 2,
            y: IslandLayout.height - s.height,
            width: s.width,
            height: s.height
        )
    }

    // MARK: 菜单栏状态栏
    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem?.button {
            let img = NSImage(systemSymbolName: "circle.fill", accessibilityDescription: "Mac 灵动岛")
            img?.isTemplate = true
            button.image = img
            button.image?.size = NSSize(width: 16, height: 16)
        }
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "展开 / 收缩灵动岛", action: #selector(toggleIsland), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "模拟一条通知", action: #selector(simulateNotif), keyEquivalent: "n"))
        menu.addItem(NSMenuItem(title: "启动 5 分钟倒计时", action: #selector(startTimerAction), keyEquivalent: "t"))
        menu.addItem(NSMenuItem(title: "今日日程", action: #selector(showCalendar), keyEquivalent: "c"))
        menu.addItem(NSMenuItem(title: "摄像头预览", action: #selector(showWebcam), keyEquivalent: "v"))
        menu.addItem(NSMenuItem.separator())
        let onlyItem = NSMenuItem(title: "只进岛：关闭桌面横幅", action: #selector(toggleIslandOnly), keyEquivalent: "i")
        onlyItem.state = banner.islandOnly ? .on : .off
        islandOnlyItem = onlyItem
        menu.addItem(onlyItem)
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "退出", action: #selector(quit), keyEquivalent: "q"))
        statusItem?.menu = menu
    }

    @objc private func toggleIsland() {
        model.toggleExpand()
    }

    @objc private func startTimerAction() {
        model.startTimer()
    }

    @objc private func showCalendar() {
        model.scene = .calendar
        model.expanded = true
    }

    @objc private func showWebcam() {
        WebcamManager.shared.start()
        model.webcamOn = true
        model.scene = .webcam
        model.expanded = true
    }

    @objc private func simulateNotif() {
        model.simulateNotification()
    }

    @objc private func toggleIslandOnly() {
        if banner.islandOnly {
            banner.restoreBanners()
        } else {
            banner.enableIslandOnly()
        }
        islandOnlyItem?.state = banner.islandOnly ? .on : .off
    }

    @objc private func quit() {
        NSApplication.shared.terminate(nil)
    }
}
