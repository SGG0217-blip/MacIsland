import AppKit
import ApplicationServices

/// 一条从通知中心读取到的通知
struct IslandNotice: Equatable {
    let src: String
    let title: String
    let body: String
    let id: String
    let bundle: String
    var key: String { id }
}

/// 通过辅助功能（AX）轮询通知中心面板，发现新增通知时回调。
/// 前置条件：本 App 已在「系统设置 → 隐私与安全性 → 辅助功能」中被勾选授权。
final class NotificationSource {

    private var timer: Timer?
    private var watcher: Timer?
    private var seen = Set<String>()
    private var didBaseline = false
    var onNew: ((IslandNotice) -> Void)?

    /// 当前是否已获得辅助功能权限
    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// 弹出系统授权对话框，引导用户到辅助功能列表勾选
    func requestTrust() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
    }

    /// 未授权期间轮询检测权限，一旦被勾选就自动开始抓取，无需重启 App
    func watchForTrust() {
        watcher?.invalidate()
        watcher = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Self.log("watcher trusted=\(NotificationSource.isTrusted)")
            guard let self = self, NotificationSource.isTrusted else { return }
            self.watcher?.invalidate()
            self.start()
        }
    }

    func start() {
        Self.log("start trusted=\(AXIsProcessTrusted())")
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: true) { [weak self] _ in
            self?.poll()
        }
        poll()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    // MARK: - 轮询解析
    private func poll() {
        let trusted = AXIsProcessTrusted()
        guard let nc = NSWorkspace.shared.runningApplications.first(where: {
            ($0.bundleIdentifier ?? "") == "com.apple.notificationcenterui"
        }) else {
            Self.log("nc not found trusted=\(trusted)")
            return
        }

        let ax = AXUIElementCreateApplication(nc.processIdentifier)
        var windows: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(ax, kAXWindowsAttribute as CFString, &windows)
        if err != .success {
            Self.log("AX error=\(err.rawValue) trusted=\(trusted)")
            return
        }
        guard let wins = windows as? [AXUIElement] else {
            Self.log("windows cast fail trusted=\(trusted)")
            return
        }

        var entries: [IslandNotice] = []
        for w in wins { collect(w, &entries) }
        Self.log("poll trusted=\(trusted) nc=\(nc.processIdentifier) windows=\(wins.count) entries=\(entries.count)")

        // 首轮作为基线，不把历史通知弹上岛
        if !didBaseline {
            for e in entries { seen.insert(e.key) }
            didBaseline = true
            return
        }

        for e in entries {
            if !seen.contains(e.key) {
                seen.insert(e.key)
                onNew?(e)
            }
        }
        // 控制去重集合大小
        if seen.count > 60 { seen.removeAll(keepingCapacity: true) }
    }

    /// 递归收集通知条目：AXDescription 作为来源，子树内 StaticText 依次为标题、正文
    private func collect(_ el: AXUIElement, _ out: inout [IslandNotice]) {
        var desc: CFTypeRef?
        AXUIElementCopyAttributeValue(el, kAXDescriptionAttribute as CFString, &desc)
        if let d = desc as? String, !d.trimmingCharacters(in: .whitespaces).isEmpty {
            var texts: [String] = []
            collectTexts(el, &texts)
            if !texts.isEmpty {
                out.append(IslandNotice(src: d,
                                        title: texts[0],
                                        body: texts.count > 1 ? texts[1] : "",
                                        id: d + "|" + texts[0] + "|" + (texts.count > 1 ? texts[1] : ""),
                                        bundle: ""))
            }
        }
        var kids: CFTypeRef?
        if AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &kids) == .success,
           let arr = kids as? [AXUIElement] {
            for k in arr { collect(k, &out) }
        }
    }

    static func log(_ msg: String) {
        let line = "\(Date()): \(msg)\n"
        guard let data = line.data(using: .utf8) else { return }
        let url = URL(fileURLWithPath: "/tmp/macisland_ax.log")
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(data); h.closeFile()
        } else {
            try? data.write(to: url)
        }
    }

    private func collectTexts(_ el: AXUIElement, _ acc: inout [String]) {
        var role: CFTypeRef?
        AXUIElementCopyAttributeValue(el, kAXRoleAttribute as CFString, &role)
        if (role as? String) == kAXStaticTextRole {
            var v: CFTypeRef?
            AXUIElementCopyAttributeValue(el, kAXValueAttribute as CFString, &v)
            if let s = v as? String, !s.trimmingCharacters(in: .whitespaces).isEmpty {
                acc.append(s)
            }
        }
        var kids: CFTypeRef?
        if AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &kids) == .success,
           let arr = kids as? [AXUIElement] {
            for k in arr { collectTexts(k, &acc) }
        }
    }
}
