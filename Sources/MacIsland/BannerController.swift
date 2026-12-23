import AppKit
import Foundation

/// 控制系统通知的桌面横幅（ncprefs.plist flags 位域）。
/// bit3=横幅，bit4=警告；两者都清 0 即 alert style=None：桌面不弹原生横幅，通知仍入库、岛仍能从本地库读到。
final class BannerController {
    static let shared = BannerController()

    private let prefsPath = ("~/Library/Preferences/com.apple.ncprefs.plist" as NSString).expandingTildeInPath
    private let backupDir = ("~/Library/Application Support/MacIsland" as NSString).expandingTildeInPath
    private let backupURL: URL

    private let bitBanner = 1 << 3
    private let bitAlert = 1 << 4

    private init() {
        backupURL = URL(fileURLWithPath: backupDir).appendingPathComponent("banner_flags.json")
    }

    /// 当前是否处于“只进岛”状态（存在备份即视为已切换到只进岛）
    var islandOnly: Bool { FileManager.default.fileExists(atPath: backupURL.path) }

    private func readPrefs() -> NSMutableDictionary? {
        NSMutableDictionary(contentsOfFile: prefsPath)
    }

    private func writePrefs(_ d: NSDictionary) {
        d.write(toFile: prefsPath, atomically: true)
    }

    private func readBackup() -> [String: Int] {
        guard let data = try? Data(contentsOf: backupURL),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Int] else { return [:] }
        return obj
    }

    private func writeBackup(_ map: [String: Int]) {
        try? FileManager.default.createDirectory(atPath: backupDir, withIntermediateDirectories: true)
        if let data = try? JSONSerialization.data(withJSONObject: map) {
            try? data.write(to: backupURL)
        }
    }

    /// 关闭全部 App 的桌面横幅，通知只由灵动岛显示
    func enableIslandOnly() {
        guard let prefs = readPrefs(), let apps0 = prefs["apps"] as? NSArray else { return }
        let apps = apps0.mutableCopy() as! NSMutableArray
        prefs["apps"] = apps
        var backup = readBackup()
        for i in 0..<apps.count {
            guard let app = (apps[i] as? NSDictionary)?.mutableCopy() as? NSMutableDictionary,
                  let bid = app["bundle-id"] as? String,
                  let f = (app["flags"] as? NSNumber)?.intValue else { continue }
            if backup[bid] == nil { backup[bid] = f }
            app["flags"] = f & ~(bitBanner | bitAlert)
            apps[i] = app
        }
        writeBackup(backup)
        writePrefs(prefs)
        restartNotifServices()
    }

    /// 还原被关闭的桌面横幅，回到系统默认提醒样式
    func restoreBanners() {
        let backup = readBackup()
        guard let prefs = readPrefs(), let apps0 = prefs["apps"] as? NSArray else { return }
        let apps = apps0.mutableCopy() as! NSMutableArray
        prefs["apps"] = apps
        for i in 0..<apps.count {
            guard let app = (apps[i] as? NSDictionary)?.mutableCopy() as? NSMutableDictionary,
                  let bid = app["bundle-id"] as? String, let orig = backup[bid] else { continue }
            app["flags"] = orig
            apps[i] = app
        }
        writePrefs(prefs)
        try? FileManager.default.removeItem(at: backupURL)
        restartNotifServices()
    }

    private func restartNotifServices() {
        for name in ["usernoted", "NotificationCenter"] {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
            p.arguments = [name]
            try? p.run()
            p.waitUntilExit()
        }
    }
}
