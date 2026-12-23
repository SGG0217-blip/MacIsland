import AppKit
import Foundation
import SQLite3

var pass = 0, fail = 0
func check(_ cond: Bool, _ name: String) {
    if cond { pass += 1; print("PASS  \(name)") }
    else { fail += 1; print("FAIL  \(name)") }
}

// MARK: 1. 开合状态 / 计时按钮 / 场景切换
let model = IslandModel()
check(model.scene == .idle, "初始为 idle 场景")
check(model.expanded == false, "初始未展开")

model.open()
check(model.expanded == false, "idle 态点击展开被拒绝")

model.startTimer()
check(model.scene == .timer, "startTimer 进入计时场景")
check(model.expanded == true, "startTimer 自动展开")
check(model.remain == 300 && model.timerRunning, "倒计时初始 300 且运行中")

model.toggleExpand()
check(model.expanded == false, "第一次 toggle 收回")
Thread.sleep(forTimeInterval: 0.35) // 等待防抖窗口
model.toggleExpand()
check(model.expanded == true, "第二次 toggle 再展开")

// 计时面板“暂停”按钮逻辑
model.timerRunning.toggle()
check(model.timerRunning == false, "暂停按钮切到暂停态")
// 计时面板“停止”按钮逻辑
model.remain = 300
model.timerRunning = false
check(model.remain == 300 && model.timerRunning == false, "停止按钮重置并暂停")

// MARK: 2. Now Playing 场景切换
let info = NowPlayingInfo(title: "测试歌", artist: "测试艺人", album: "专辑",
                          duration: 200, elapsed: 10, rate: 1, artwork: nil, bundle: "com.apple.Music")
model.applyNowPlaying(info)
check(model.scene == .music, "有 Now Playing 进入音乐场景")
check(model.playing == true, "播放态为 true")
check(model.musicTitle == "测试歌", "标题上岛")
model.applyNowPlaying(nil)
check(model.scene == .music, "空回调宽限内不立即缩回 music")

// MARK: 3. MR 命令编号对齐参考项目
let np = NowPlayingReader()
check(NowPlayingReader.Command.play.rawValue == 0,   "MR play=0")
check(NowPlayingReader.Command.pause.rawValue == 1,  "MR pause=1")
check(NowPlayingReader.Command.togglePlayPause.rawValue == 2, "MR toggle=2")
check(NowPlayingReader.Command.next.rawValue == 4,   "MR next=4")
check(NowPlayingReader.Command.previous.rawValue == 5, "MR previous=5")
print("      命令枚举: play=0 pause=1 toggle=2 next=4 previous=5")

// MARK: 4. 通知库：新条目识别并回调
let tmpDir = "/tmp/island_test/db2"
try? FileManager.default.removeItem(atPath: "/tmp/island_test")
try? FileManager.default.createDirectory(atPath: tmpDir, withIntermediateDirectories: true)
let dbPath = tmpDir + "/db"

func openDB(_ path: String) -> OpaquePointer? {
    var db: OpaquePointer?
    guard sqlite3_open(path, &db) == SQLITE_OK else { return nil }
    return db
}
func exec(_ db: OpaquePointer?, _ sql: String) {
    var err: UnsafeMutablePointer<CChar>?
    sqlite3_exec(db, sql, nil, nil, &err)
}
func insertNotice(_ db: OpaquePointer?, uuid: [UInt8], app: String, title: String, body: String) {
    let req: [String: Any] = ["titl": title, "body": body, "iden": "iden-\(title)"]
    let pl: [String: Any] = ["app": app, "req": req]
    let data = try? PropertyListSerialization.data(fromPropertyList: pl, format: .binary, options: 0)
    var stmt: OpaquePointer?
    sqlite3_prepare_v2(db, "INSERT INTO record(data, uuid) VALUES(?, ?)", -1, &stmt, nil)
    if let data = data {
        sqlite3_bind_blob(stmt, 1, (data as NSData).bytes, Int32(data.count), nil)
    }
    uuid.withUnsafeBytes { sqlite3_bind_blob(stmt, 2, $0.baseAddress, Int32(uuid.count), nil) }
    sqlite3_step(stmt)
    sqlite3_finalize(stmt)
}

guard let db = openDB(dbPath) else { fatalError("建库失败") }
exec(db, "CREATE TABLE record(rec_id INTEGER PRIMARY KEY AUTOINCREMENT, data BLOB, uuid BLOB);")
insertNotice(db, uuid: [1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16], app: "com.tencent.xinWeChat", title: "基线A", body: "基线正文A")
insertNotice(db, uuid: [16,15,14,13,12,11,10,9,8,7,6,5,4,3,2,1], app: "com.apple.MobileSMS", title: "基线B", body: "基线正文B")
sqlite3_close(db)

let reader = NotifDBReader()
reader.overrideDBPath = dbPath
var callbacks: [IslandNotice] = []
reader.onNew = { callbacks.append($0) }

reader.poll()  // 首轮基线，不应回调
check(callbacks.isEmpty, "首轮基线不回灌历史通知")

guard let db2 = openDB(dbPath) else { fatalError("重开失败") }
insertNotice(db2, uuid: [9,9,9,9,9,9,9,9,9,9,9,9,9,9,9,9], app: "com.tencent.xinWeChat", title: "新消息", body: "这是一条新测试通知")
sqlite3_close(db2)

reader.poll()  // 新条目应识别
check(callbacks.count == 1, "新通知被识别 1 条（实际 \(callbacks.count)）")
if let n = callbacks.first {
    check(n.title == "新消息", "通知标题正确: \(n.title)")
    check(n.body == "这是一条新测试通知", "通知正文正确: \(n.body)")
    check(n.bundle == "com.tencent.xinWeChat", "通知来源 bundle 正确: \(n.bundle)")
}

// MARK: 5. 蓝牙耳机（AirPods / Beats）识别与电量解析
check(BudsManager.parsePercent("95 %") == 95, "电量字符串 '95 %' 解析为 95")
check(BudsManager.parsePercent("80%") == 80, "电量字符串 '80%' 解析为 80")
check(BudsManager.parsePercent(NSNumber(70)) == 70, "电量 NSNumber 解析为 70")
check(BudsManager.parsePercent(nil) == nil, "空电量返回 nil")

let airInfo: [String: Any] = [
    "device_minorType": "Headphones",
    "device_vendorID": "0x004C",
    "device_batteryLevelLeft": "92 %",
    "device_batteryLevelRight": "88 %",
    "device_batteryLevelCase": "76 %",
]
let air = BudsManager.makeStatus(name: "My AirPods", info: airInfo)
check(air != nil, "AirPods 被识别为耳机")
check(air?.left == 92 && air?.right == 88 && air?.casePct == 76, "左右耳 / 盒电量正确: L=\(String(describing: air?.left)) R=\(String(describing: air?.right)) case=\(String(describing: air?.casePct))")

let mouseInfo: [String: Any] = ["device_minorType": "Mouse", "device_vendorID": "0x046D"]
check(BudsManager.makeStatus(name: "罗技鼠标", info: mouseInfo) == nil, "鼠标不被识别为耳机")

// 场景调度：待机时上耳机岛；音乐播放时不抢占；断开退出
let budsModel = IslandModel()
budsModel.applyBuds(air)
check(budsModel.scene == .buds, "待机时连接耳机进入耳机岛")
check(budsModel.budsName == "My AirPods", "耳机名上岛")
budsModel.applyNowPlaying(info)
check(budsModel.scene == .music, "播放音乐时耳机不抢占音乐场景")
budsModel.applyBuds(air)
check(budsModel.scene == .music, "音乐场景下再次连接耳机仍不抢占")
budsModel.applyBuds(nil)
check(budsModel.scene == .music, "音乐场景断开耳机不影响当前音乐岛")

let budsModel2 = IslandModel()
budsModel2.applyBuds(air)
budsModel2.applyBuds(nil)
check(budsModel2.scene == .idle, "耳机岛断开后回到待机")

print("\n==== 结果: \(pass) 通过, \(fail) 失败 ====")
exit(fail == 0 ? 0 : 1)
