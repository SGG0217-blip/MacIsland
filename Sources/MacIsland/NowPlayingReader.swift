import AppKit
import Foundation
import Darwin

/// 一条系统 Now Playing 信息（当前播放器正在播放的内容）
struct NowPlayingInfo {
    var title: String
    var artist: String
    var album: String
    var duration: Double
    var elapsed: Double
    var rate: Double            // 1 = 播放，0 = 暂停
    var artwork: NSImage?
    var bundle: String
}

/// 通过私有框架 MediaRemote 读取其他播放器（QQ音乐、Apple 音乐、Spotify、浏览器等）的 Now Playing。
/// macOS 13 上 MRMediaRemoteGetNowPlayingInfo 可直接用；15.4 后才限制为仅 Apple 签名进程。
final class NowPlayingReader {

    var onUpdate: ((NowPlayingInfo?) -> Void)?

    private typealias Block = @convention(block) (CFDictionary?) -> Void
    private typealias GetInfoFunc = @convention(c) (DispatchQueue, @escaping Block) -> Void
    private typealias RegisterFunc = @convention(c) (DispatchQueue) -> Void
    // 对齐 Boring Notch：MRMediaRemoteSendCommand 真实签名是两参 (命令编号, 选项)，无队列与回调
    private typealias SendCmdFunc = @convention(c) (Int, AnyObject?) -> Void

    /// MediaRemote 命令编号（经开源项目 Boring Notch 实测对齐）：play=0 pause=1 toggle=2 next=4 previous=5
    enum Command: UInt32 {
        case play = 0
        case pause = 1
        case togglePlayPause = 2
        case next = 4
        case previous = 5

        /// AppleScript 动词（仅 Apple 音乐 / Spotify 等带 sdef 的播放器可用）
        var appleVerb: String {
            switch self {
            case .play: return "play"
            case .pause: return "pause"
            case .togglePlayPause: return "playpause"
            case .next: return "next track"
            case .previous: return "previous track"
            }
        }
        /// 对应系统媒体键码（NX_KEYTYPE）：16 播放/暂停，17 下一曲，18 上一曲
        var mediaKey: UInt16 {
            switch self {
            case .play, .pause, .togglePlayPause: return 16
            case .next: return 17
            case .previous: return 18
            }
        }
    }

    private var getInfo: GetInfoFunc?
    private var sendCommand: SendCmdFunc?
    private var timer: Timer?
    private var lastElapsed: Double = -1
    private var lastTitle = ""
    private var currentBundle = ""
    private let mrPath = "/System/Library/PrivateFrameworks/MediaRemote.framework"

    init() { load() }

    private func load() {
        // 对齐 Boring Notch：用 CFBundle 取函数指针，比 dlopen/dlsym 更稳
        guard let bundle = CFBundleCreate(
            kCFAllocatorDefault,
            NSURL(fileURLWithPath: mrPath) as CFURL) else { return }
        if let p = CFBundleGetFunctionPointerForName(bundle, "MRMediaRemoteGetNowPlayingInfo" as CFString) {
            getInfo = unsafeBitCast(p, to: GetInfoFunc.self)
        }
        if let r = CFBundleGetFunctionPointerForName(bundle, "MRMediaRemoteRegisterForNowPlayingNotifications" as CFString) {
            let reg = unsafeBitCast(r, to: RegisterFunc.self)
            reg(.main)
        }
        if let c = CFBundleGetFunctionPointerForName(bundle, "MRMediaRemoteSendCommand" as CFString) {
            sendCommand = unsafeBitCast(c, to: SendCmdFunc.self)
        }
        Self.npLog("load symbols getInfo=\(getInfo != nil) sendCommand=\(sendCommand != nil)")
    }

    /// 发送媒体命令：① MR 远程命令 ② AppleScript 兜底（Apple 音乐/Spotify）③ 系统媒体键兜底
    func send(_ command: Command) {
        sendCommand?(Int(command.rawValue), nil)
        appleScriptCommand(command)
        postMediaKey(command.mediaKey)
    }

    /// 仅对带 AppleScript 字典的播放器（Apple 音乐、Spotify）用脚本兜底控制
    private func appleScriptCommand(_ command: Command) {
        var app: String?
        switch currentBundle {
        case "com.apple.Music": app = "Music"
        case "com.spotify.client": app = "Spotify"
        default: return
        }
        guard let app = app else { return }
        let script = "tell application \"\(app)\" to \(command.appleVerb)"
        DispatchQueue.global().async {
            let s = NSAppleScript(source: script)
            var err: NSDictionary?
            s?.executeAndReturnError(&err)
        }
    }

    /// 模拟系统媒体键按下+抬起。事件为 systemDefined，data1 高 16 位键码、位 8-15 为 0xA(按下)/0xB(抬起)。
    private func postMediaKey(_ key: UInt16) {
        func ev(down: Bool) -> NSEvent? {
            let stateByte: Int = down ? 0x0A : 0x0B
            let data1 = (Int(key) << 16) | (stateByte << 8)
            return NSEvent.otherEvent(
                with: .systemDefined,
                location: .zero,
                modifierFlags: NSEvent.ModifierFlags(rawValue: 0xA00),
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                subtype: 8,
                data1: data1,
                data2: 0)
        }
        ev(down: true)?.cgEvent?.post(tap: .cghidEventTap)
        ev(down: false)?.cgEvent?.post(tap: .cghidEventTap)
    }

    func start() {
        poll()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.poll()
        }
    }

    private func poll() {
        guard let getInfo = getInfo else { return }
        getInfo(.main) { [weak self] dict in
            self?.handle(dict)
        }
    }

    private func handle(_ dict: CFDictionary?) {
        guard let ns = dict as? NSDictionary else {
            Self.npLog("handle nil dict")
            onUpdate?(nil)
            return
        }
        func str(_ k: String) -> String { ns[k] as? String ?? "" }
        func num(_ k: String) -> Double { (ns[k] as? NSNumber)?.doubleValue ?? 0 }

        let title = str("kMRMediaRemoteNowPlayingInfoTitle")
        let artist = str("kMRMediaRemoteNowPlayingInfoArtist")
        let album = str("kMRMediaRemoteNowPlayingInfoAlbum")
        let duration = num("kMRMediaRemoteNowPlayingInfoDuration")
        let elapsed = num("kMRMediaRemoteNowPlayingInfoElapsedTime")
        // 部分播放器不填速率键：新曲目默认播放，之后用进度是否增长判断播放/暂停
        let isPlaying: Bool
        if let r = ns["kMRMediaRemoteNowPlayingInfoPlaybackRate"] as? NSNumber {
            isPlaying = r.doubleValue > 0.5
        } else if title != lastTitle {
            isPlaying = true
        } else {
            isPlaying = elapsed - lastElapsed > 0.5
        }
        lastElapsed = elapsed
        lastTitle = title
        let rate: Double = isPlaying ? 1.0 : 0.0

        var artwork: NSImage?
        if let data = ns["kMRMediaRemoteNowPlayingInfoArtworkData"] as? Data {
            artwork = NSImage(data: data)
        }
        let client = ns["kMRMediaRemoteNowPlayingInfoClientPropertiesData"] as? Data
        let bundle = Self.extractBundle(client)
        currentBundle = bundle

        // 没有标题视为当前无播放内容
        guard !title.isEmpty else {
            Self.npLog("empty title -> nil")
            onUpdate?(nil)
            return
        }
        Self.npLog("update: \(title) | \(artist) | e=\(Int(elapsed)) rate=\(rate) bundle=\(bundle)")
        onUpdate?(NowPlayingInfo(title: title, artist: artist, album: album,
                                 duration: duration, elapsed: elapsed, rate: rate,
                                 artwork: artwork, bundle: bundle))
    }

    private static func npLog(_ msg: String) {
        let line = "\(Date()): \(msg)\n"
        guard let data = line.data(using: .utf8) else { return }
        let url = URL(fileURLWithPath: "/tmp/macisland_np.log")
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(data); h.closeFile()
        } else { try? data.write(to: url) }
    }

    /// ClientPropertiesData 是一段含 bundle id 的二进制片段：按 ASCII 字节拼出可打印串，再正则提取 com.xxx
    private static func extractBundle(_ data: Data?) -> String {
        guard let data = data, !data.isEmpty else { return "" }
        var chars = [UInt8]()
        chars.reserveCapacity(data.count)
        for b in data {
            if b >= 32 && b <= 126 { chars.append(b) }
            else { chars.append(0) } // 非可打印字节用占位符断开，避免跨片段粘连
        }
        guard let ascii = String(bytes: chars, encoding: .ascii) else { return "" }
        if let r = ascii.range(of: #"com\.[A-Za-z0-9.\-]+"#, options: .regularExpression) {
            return String(ascii[r])
        }
        return ""
    }
}
