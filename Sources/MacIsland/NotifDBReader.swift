import AppKit
import Foundation
import SQLite3

/// 直读本地通知数据库（notificationcenter db2），不依赖横幅是否显示、也不依赖 AX 授权。
/// 轮询 record 表，按通知 iden/uuid 去重，发现新增通知回调上岛。
final class NotifDBReader {

    var onNew: ((IslandNotice) -> Void)?
    /// 测试钩子：指定通知库路径；生产为 nil，走系统目录扫描
    var overrideDBPath: String?
    private var timer: Timer?
    private var seen = Set<String>()
    private var didBaseline = false
    /// 缓存定位到的真库路径，避免每轮都全盘遍历 /private/var/folders 并开库统计
    private var cachedDB: String?

    func start() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
            self?.poll()
        }
        poll()
    }

    // MARK: - 数据库定位与读取
    private func findDB() -> String? {
        let fm = FileManager.default
        if let overrideDBPath, fm.fileExists(atPath: overrideDBPath) { return overrideDBPath }
        if let cached = cachedDB, fm.fileExists(atPath: cached) { return cached }
        let base = "/private/var/folders"
        var candidates: [String] = []
        guard let tops = try? fm.contentsOfDirectory(atPath: base) else { return nil }
        for t in tops {
            let tdir = base + "/" + t
            guard let mids = try? fm.contentsOfDirectory(atPath: tdir) else { continue }
            for m in mids {
                let p = "\(tdir)/\(m)/0/com.apple.notificationcenter/db2/db"
                if fm.fileExists(atPath: p) { candidates.append(p) }
            }
        }
        // 可能存在一个空副本库（WAL 为空、record 0 条）；逐个打开统计行数，取记录最多的真库
        var best: String? = nil
        var bestCount = -1
        for p in candidates {
            var db: OpaquePointer?
            guard sqlite3_open(p, &db) == SQLITE_OK else { continue }
            var cntStmt: OpaquePointer?
            var count = 0
            if sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM record;", -1, &cntStmt, nil) == SQLITE_OK,
               sqlite3_step(cntStmt) == SQLITE_ROW {
                count = Int(sqlite3_column_int(cntStmt, 0))
            }
            sqlite3_finalize(cntStmt)
            sqlite3_close(db)
            if count > bestCount { bestCount = count; best = p }
        }
        Self.log("findDB candidates=\(candidates.count) best=\(best ?? "nil") count=\(bestCount)")
        cachedDB = best
        return best
    }

    func poll() {
        guard let srcDB = findDB() else { Self.log("db not found"); return }
        // 常驻进程内直接打开源库会停留在旧 WAL 快照，这里复制到临时目录再读，拿到最新帧。
        let fm = FileManager.default
        let tmpDir = URL(fileURLWithPath: "/tmp/macisland_db")
        try? fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        let srcDir = URL(fileURLWithPath: srcDB).deletingLastPathComponent()
        let tmpDB = tmpDir.appendingPathComponent("db")
        for suffix in ["", "-wal", "-shm"] {
            let src = srcDir.appendingPathComponent("db" + suffix)
            let dst = tmpDir.appendingPathComponent("db" + suffix)
            try? fm.removeItem(at: dst)
            // WAL 正被 usernoted 持有，copyItem 偶发静默失败会留下 0 字节 wal；
            // 改用 Data 共享读取后原子写回，保证新帧随 WAL 一并复制过来。
            if fm.fileExists(atPath: src.path),
               let data = try? Data(contentsOf: src, options: .mappedIfSafe) {
                try? data.write(to: dst, options: .atomic)
            }
        }

        var db: OpaquePointer?
        let openCode = sqlite3_open(tmpDB.path, &db)
        guard openCode == SQLITE_OK else { Self.log("open fail \(openCode)"); return }
        defer { sqlite3_close(db) }

        var cntStmt: OpaquePointer?
        var total = -1
        if sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM record;", -1, &cntStmt, nil) == SQLITE_OK,
           sqlite3_step(cntStmt) == SQLITE_ROW {
            total = Int(sqlite3_column_int(cntStmt, 0))
        }
        sqlite3_finalize(cntStmt)
        Self.log("total=\(total)")

        var stmt: OpaquePointer?
        let sql = "SELECT rec_id, data, uuid FROM record ORDER BY rec_id DESC LIMIT 30;"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            sqlite3_finalize(stmt)
            Self.log("prepare fail")
            return
        }
        defer { sqlite3_finalize(stmt) }

        var entries: [IslandNotice] = []
        var rows = 0
        while sqlite3_step(stmt) == SQLITE_ROW {
            rows += 1
            let recId = Int(sqlite3_column_int(stmt, 0))
            guard let ptr = sqlite3_column_blob(stmt, 1) else { continue }
            let len = Int(sqlite3_column_bytes(stmt, 1))
            let data = Data(bytes: ptr, count: len)
            guard let pl = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String:Any] else { continue }

            let app = pl["app"] as? String ?? ""
            let req = pl["req"] as? [String:Any]
            let titl = req?["titl"] as? String ?? ""
            let body = (req?["body"] as? String) ?? (req?["subt"] as? String) ?? ""

            // rec_id 为自增唯一整数，作为去重指纹最稳定；uuid blob 字节提取在多列读取时偶发越界，仅兜底。
            var key = String(recId)
            if key.isEmpty || recId == 0 {
                if let u = sqlite3_column_blob(stmt, 2) {
                    let ulen = Int(sqlite3_column_bytes(stmt, 2))
                    let udata = Data(bytes: u, count: ulen)
                    key = udata.map { String(format: "%02x", $0) }.joined()
                }
                if key.isEmpty { key = req?["iden"] as? String ?? "" }
            }
            if key.isEmpty { continue }

            entries.append(IslandNotice(src: appName(app), title: titl, body: body, id: key, bundle: app))
        }

        // 首轮做基线，不把历史通知全堆到岛上
        if !didBaseline {
            for e in entries { seen.insert(e.key) }
            didBaseline = true
            Self.log("baseline rows=\(rows) entries=\(entries.count)")
            return
        }

        var fresh = 0
        for e in entries {
            if !seen.contains(e.key) {
                seen.insert(e.key)
                fresh += 1
                onNew?(e)
            }
        }
        Self.log("rows=\(rows) entries=\(entries.count) fresh=\(fresh)")
        if seen.count > 80 { seen.removeAll(keepingCapacity: true) }
    }

    private static func log(_ msg: String) {
        let line = "\(Date()): \(msg)\n"
        guard let data = line.data(using: .utf8) else { return }
        let url = URL(fileURLWithPath: "/tmp/macisland_db.log")
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(data); h.closeFile()
        } else {
            try? data.write(to: url)
        }
    }

    // MARK: - bundle id → 可读名称
    private func appName(_ bundle: String) -> String {
        let manual: [String:String] = [
            "com.tencent.xinWeChat": "微信",
            "com.tencent.QQ": "QQ",
            "com.apple.mail": "邮件",
            "com.apple.MobileSMS": "信息",
            "com.apple.ScriptEditor2": "脚本编辑器",
            "eu.exelban.Stats": "Stats"
        ]
        if let m = manual[bundle] { return m }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle),
           let name = Bundle(url: url)?.localizedInfoDictionary?["CFBundleName"] as? String,
           !name.isEmpty { return name }
        return bundle
    }
}
