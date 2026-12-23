import SwiftUI
import AVFoundation

struct IslandView: View {
    @ObservedObject var model: IslandModel
    @ObservedObject private var cam = WebcamManager.shared
    /// 音乐封面在紧凑态 ↔ 展开态之间的连续几何过渡
    @Namespace private var albumNS

    private var size: CGSize { model.size(for: model.scene, expanded: model.expanded) }
    /// 紧凑态为全胶囊圆角，展开态过渡为大圆角面板
    private var radius: CGFloat { model.expanded ? 30 : size.height / 2 }

    var body: some View {
        VStack(spacing: 0) {
            capsule
            Spacer(minLength: 0)
        }
        .frame(width: IslandLayout.width, height: IslandLayout.height)
        .background(Color.clear)
    }

    /// 跟手的轻回弹弹簧：展开/收缩、场景切换、尺寸圆角统一走这一组插值（对齐参考项目 0.32/0.76）
    private var islandSpring: Animation {
        .interactiveSpring(response: 0.32, dampingFraction: 0.76, blendDuration: 0)
    }

    // MARK: 胶囊容器（单一弹簧驱动 宽 / 高 / 圆角 / 场景内容 连续插值）
    private var capsule: some View {
        ZStack {
            Group {
                if model.expanded { expandedContent } else { compactContent }
            }
            .transition(.opacity.combined(with: .scale(scale: 0.92, anchor: .center)))
        }
        .frame(width: size.width, height: size.height)
        .background(Color.black)
        .foregroundColor(.white)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .animation(islandSpring, value: model.expanded)
        .animation(islandSpring, value: model.scene)
        // 点空白处切换展开；内部 Button 由 SwiftUI 原生优先响应，不被外层手势吞掉
        .onTapGesture {
            if model.scene != .idle {
                model.toggleExpand()
            }
        }
    }

    // MARK: - 紧凑态内容
    @ViewBuilder private var compactContent: some View {
        switch model.scene {
        case .idle:
            Circle().fill(Color(red: 48/255, green: 209/255, blue: 88/255)).frame(width: 8, height: 8)
                .islandTransition()

        case .music:
            HStack(spacing: 12) {
                ArtworkView(image: model.musicArtwork, size: 26)
                    .matchedGeometryEffect(id: "albumArt", in: albumNS, isSource: true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.musicTitle).font(.system(size: 13, weight: .semibold))
                    Text(model.musicArtist).font(.system(size: 11)).opacity(0.6)
                }
                Spacer(minLength: 0)
                WaveView(animating: model.playing)
            }
            .padding(.horizontal, 18)
            .islandTransition()

        case .timer:
            HStack(spacing: 12) {
                Circle().fill(Color.orange.opacity(0.18)).frame(width: 26, height: 26)
                    .overlay(Text("⏱").font(.system(size: 13)))
                VStack(alignment: .leading, spacing: 2) {
                    Text("倒计时").font(.system(size: 13, weight: .semibold))
                    Text("\(model.fmt(model.remain)) 后提醒").font(.system(size: 11)).opacity(0.6)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18)
            .islandTransition()

        case .call:
            HStack(spacing: 12) {
                AvatarView().frame(width: 26, height: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.callAccepted ? "通话中" : "来电中…").font(.system(size: 13, weight: .semibold))
                    Text(model.callName).font(.system(size: 11)).opacity(0.6)
                }
                Spacer(minLength: 0)
                Circle().fill(Color(red: 255/255, green: 69/255, blue: 58/255)).frame(width: 8, height: 8)
            }
            .padding(.horizontal, 18)
            .islandTransition()

        case .charge:
            HStack(spacing: 12) {
                Circle().fill(Color.orange.opacity(0.18)).frame(width: 26, height: 26)
                    .overlay(Text("⚡").font(.system(size: 13)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.isCharging ? "正在充电" : "已接电源").font(.system(size: 13, weight: .semibold))
                    Text("\(model.chargePct)% · \(model.pluggedIn ? "电源适配器已连接" : "电池供电")").font(.system(size: 11)).opacity(0.6)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18)
            .islandTransition()

        case .buds:
            HStack(spacing: 12) {
                Circle().fill(Color(red: 90/255, green: 200/255, blue: 250/255).opacity(0.18)).frame(width: 26, height: 26)
                    .overlay(Image(systemName: Self.budsIcon(pid: model.budsProductID))
                        .font(.system(size: 12, weight: .semibold)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.budsName).font(.system(size: 13, weight: .semibold))
                    Text(Self.budsSubtitle(left: model.budsLeft, right: model.budsRight, casePct: model.budsCasePct))
                        .font(.system(size: 11)).opacity(0.6)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18)
            .islandTransition()

        case .record:
            HStack(spacing: 12) {
                Circle().fill(Color.orange).frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 2) {
                    Text("正在录音").font(.system(size: 13, weight: .semibold))
                    Text(model.fmt(model.recordSec) + " · 麦克风已启用").font(.system(size: 11)).opacity(0.6)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18)
            .islandTransition()

        case .notification:
            HStack(spacing: 12) {
                AppIconView(icon: model.noticeIcon(), size: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.notifTitle).font(.system(size: 13, weight: .semibold))
                    Text(model.notifBody).font(.system(size: 11)).opacity(0.6).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18)
            .islandTransition()

        case .volume:
            HStack(spacing: 10) {
                Image(systemName: model.isMuted ? "speaker.slash.fill" : "speaker.fill")
                    .font(.system(size: 13))
                    .frame(width: 16, height: 16)
                VolumeBar(pct: model.volumePct, height: 5, width: 110)
                Text("\(Int((model.volumePct * 100).rounded()))%")
                    .font(.system(size: 11)).opacity(0.7)
                    .frame(width: 34)
            }
            .padding(.horizontal, 18)
            .islandTransition()

        case .brightness:
            HStack(spacing: 10) {
                Image(systemName: "sun.max.fill")
                    .font(.system(size: 13))
                    .frame(width: 16, height: 16)
                VolumeBar(pct: model.brightnessPct, height: 5, width: 110)
                Text("\(Int((model.brightnessPct * 100).rounded()))%")
                    .font(.system(size: 11)).opacity(0.7)
                    .frame(width: 34)
            }
            .padding(.horizontal, 18)
            .islandTransition()

        case .calendar:
            HStack(spacing: 12) {
                Image(systemName: "calendar").font(.system(size: 13))
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.calendarItems.first?.title ?? "今日日程").font(.system(size: 13, weight: .semibold))
                    if let ev = model.calendarItems.first {
                        Text(Self.timeLabel(ev.start)).font(.system(size: 11)).opacity(0.6)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18)
            .islandTransition()

        case .webcam:
            HStack(spacing: 12) {
                Image(systemName: "video.fill").font(.system(size: 13))
                Text("摄像头预览中").font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18)
            .islandTransition()
        }
    }

    private static func timeLabel(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: d)
    }

    /// 紧凑态副标题：只拼有读数的耳 / 盒电量
    private static func budsSubtitle(left: Int?, right: Int?, casePct: Int?) -> String {
        var parts: [String] = []
        if let l = left { parts.append("左 \(l)%") }
        if let r = right { parts.append("右 \(r)%") }
        if let c = casePct { parts.append("盒 \(c)%") }
        return parts.isEmpty ? "已连接" : parts.joined(separator: " · ")
    }

    /// 按电量选 SF Symbol 电量图标
    private static func batteryIcon(_ pct: Int) -> String {
        switch pct {
        case 75...: return "battery.75"
        case 50...74: return "battery.50"
        case 25...49: return "battery.25"
        default: return "battery.25"
        }
    }

    /// 按蓝牙 Product ID 选耳机图标。macOS 13 仅提供 airpods(半入耳) / airpodspro(入耳硅胶) / airpodsmax(头戴)。
    /// Product ID 来自 system_profiler `device_productID`（如本机 AirPods 4 = 0x201B）；
    /// 下表待连接 Pro / Max 真机后按其 PID 补全，未匹配时默认半入耳 airpods。
    private static func budsIcon(pid: String) -> String {
        let maxPIDs: Set<String> = []   // AirPods Max 头戴
        let proPIDs: Set<String> = []   // AirPods Pro 入耳硅胶
        if maxPIDs.contains(pid) { return "airpodsmax" }
        if proPIDs.contains(pid) { return "airpodspro" }
        return "airpods"
    }

    // MARK: - 展开态内容
    @ViewBuilder private var expandedContent: some View {
        switch model.scene {
        case .idle:
            RoundedRectangle(cornerRadius: 18)
                .fill(Color(red: 120/255, green: 120/255, blue: 255/255).opacity(0.18))
                .frame(width: 60, height: 60)
                .overlay(Text("🏝").font(.system(size: 28)))

        case .music:
            VStack(spacing: 12) {
                HStack(spacing: 16) {
                    ArtworkView(image: model.musicArtwork, size: 74)
                        .matchedGeometryEffect(id: "albumArt", in: albumNS, isSource: true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(model.musicTitle).font(.system(size: 16, weight: .bold))
                        Text(model.musicArtist).font(.system(size: 13)).opacity(0.6)
                        TrackBar(pct: Double(model.musicCur) / Double(model.musicDur))
                        HStack {
                            Text(model.fmt(model.musicCur)).font(.system(size: 11)).opacity(0.55)
                            Spacer()
                            Text(model.fmt(model.musicDur)).font(.system(size: 11)).opacity(0.55)
                        }
                    }
                }
                musicControls
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)

        case .timer:
            HStack(spacing: 22) {
                ZStack {
                    Circle().stroke(Color.white.opacity(0.15), lineWidth: 7)
                    Circle()
                        .trim(from: 0, to: CGFloat(model.remain) / 300.0)
                        .stroke(Color(red: 255/255, green: 159/255, blue: 10/255), lineWidth: 7)
                        .rotationEffect(.degrees(-90))
                    Text(model.fmt(model.remain)).font(.system(size: 17, weight: .bold))
                }
                .frame(width: 84, height: 84)
                VStack(alignment: .leading, spacing: 4) {
                    Text("课堂 / 任务倒计时").font(.system(size: 13)).opacity(0.6)
                    Text(model.fmt(model.remain)).font(.system(size: 30, weight: .bold))
                    HStack(spacing: 10) {
                        PillButton(title: model.timerRunning ? "暂停" : "继续", color: .orange) {
                            model.timerRunning.toggle()
                        }
                        PillButton(title: "停止", color: Color(red: 255/255, green: 69/255, blue: 58/255)) {
                            model.remain = 300
                            model.timerRunning = false
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)

        case .call:
            HStack(spacing: 16) {
                AvatarView().frame(width: 70, height: 70)
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.callName).font(.system(size: 19, weight: .bold))
                    Text(model.callAccepted ? "已接通 · 00:12" : "移动电话")
                        .font(.system(size: 13)).opacity(0.6)
                }
                Spacer(minLength: 0)
                HStack(spacing: 16) {
                    RoundButton(color: Color(red: 255/255, green: 69/255, blue: 58/255), system: "phone.down.fill") {
                        model.callAccepted = false
                        model.scene = .idle
                        model.expanded = false
                    }
                    RoundButton(color: Color(red: 48/255, green: 209/255, blue: 88/255), system: "phone.fill") {
                        model.callAccepted = true
                    }
                }
            }
            .padding(.horizontal, 20)

        case .charge:
            HStack(spacing: 20) {
                RoundedRectangle(cornerRadius: 20)
                    .fill(Color.orange.opacity(0.18))
                    .frame(width: 64, height: 64)
                    .overlay(Text("⚡").font(.system(size: 30)))
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(model.chargePct)%").font(.system(size: 26, weight: .bold))
                    Text(model.isCharging
                         ? (model.timeToFull > 0 ? "充电中 · 预计 \(model.timeToFull) 分钟充满" : "充电中")
                         : "已接通电源").font(.system(size: 13)).opacity(0.6)
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 5).fill(Color.white.opacity(0.18))
                            RoundedRectangle(cornerRadius: 5).fill(Color.orange)
                                .frame(width: g.size.width * Double(model.chargePct) / 100.0)
                        }
                    }.frame(height: 10)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)

        case .buds:
            HStack(spacing: 20) {
                Image(systemName: Self.budsIcon(pid: model.budsProductID))
                    .font(.system(size: 34, weight: .regular))
                    .foregroundColor(Color(red: 90/255, green: 200/255, blue: 250/255))
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.budsName).font(.system(size: 17, weight: .bold))
                    Text("已连接到这台 Mac").font(.system(size: 13)).opacity(0.6)
                    HStack(spacing: 18) {
                        if let l = model.budsLeft {
                            Label("左耳 \(l)%", systemImage: Self.batteryIcon(l))
                        }
                        if let r = model.budsRight {
                            Label("右耳 \(r)%", systemImage: Self.batteryIcon(r))
                        }
                        if let c = model.budsCasePct {
                            Label("充电盒 \(c)%", systemImage: Self.batteryIcon(c))
                        }
                    }
                    .font(.system(size: 13)).opacity(0.85)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)

        case .record:
            HStack(spacing: 18) {
                RoundedRectangle(cornerRadius: 18)
                    .fill(Color.orange.opacity(0.18))
                    .frame(width: 60, height: 60)
                    .overlay(Text("🎙").font(.system(size: 28)))
                VStack(alignment: .leading, spacing: 4) {
                    Text("语音备忘录录音中").font(.system(size: 17, weight: .bold))
                    Text(model.fmt(model.recordSec)).font(.system(size: 22, weight: .bold))
                    Text("录音文件将保存在「语音备忘录」App").font(.system(size: 13)).opacity(0.6)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)

        case .notification:
            HStack(alignment: .top, spacing: 16) {
                AppIconView(icon: model.noticeIcon(), size: 54)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(model.notifApp).font(.system(size: 12, weight: .semibold)).opacity(0.6)
                        Spacer()
                        Text("现在").font(.system(size: 11)).opacity(0.4)
                    }
                    Text(model.notifTitle).font(.system(size: 16, weight: .bold))
                    Text(model.notifBody).font(.system(size: 14)).opacity(0.85)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)

        case .volume:
            HStack(spacing: 16) {
                Image(systemName: model.isMuted ? "speaker.slash.fill" : "speaker.fill")
                    .font(.system(size: 22))
                VStack(spacing: 6) {
                    VolumeBar(pct: model.volumePct, height: 8, width: 220)
                    Text("\(Int((model.volumePct * 100).rounded()))%")
                        .font(.system(size: 12)).opacity(0.7)
                }
            }
            .padding(.horizontal, 20)

        case .brightness:
            HStack(spacing: 16) {
                Image(systemName: "sun.max.fill")
                    .font(.system(size: 22))
                VStack(spacing: 6) {
                    VolumeBar(pct: model.brightnessPct, height: 8, width: 220)
                    Text("\(Int((model.brightnessPct * 100).rounded()))%")
                        .font(.system(size: 12)).opacity(0.7)
                }
            }
            .padding(.horizontal, 20)

        case .calendar:
            VStack(alignment: .leading, spacing: 10) {
                Text("今日日程").font(.system(size: 13, weight: .semibold)).opacity(0.6)
                if model.calendarItems.isEmpty {
                    Text("暂无日程").font(.system(size: 15)).opacity(0.6)
                } else {
                    ForEach(model.calendarItems.prefix(4)) { ev in
                        HStack(spacing: 12) {
                            Text(Self.timeLabel(ev.start)).font(.system(size: 13)).opacity(0.7)
                            Text(ev.title).font(.system(size: 14, weight: .semibold))
                            Spacer()
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)

        case .webcam:
            VStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16).fill(Color.white.opacity(0.08))
                    if cam.previewLayer == nil {
                        VStack(spacing: 6) {
                            Image(systemName: "video.slash.fill").font(.system(size: 22)).opacity(0.6)
                            Text("摄像头未开启或未授权").font(.system(size: 12)).opacity(0.6)
                        }
                    }
                    WebcamPreview(layer: cam.previewLayer)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                }
                .frame(width: 340, height: 170)
                Button {
                    WebcamManager.shared.stop()
                    model.webcamOn = false
                    model.scene = .idle
                    model.expanded = false
                } label: {
                    Text("关闭摄像头").font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 16).padding(.vertical, 8)
                        .background(Color.red).clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
        }
    }

    private var musicControls: some View {
        HStack(spacing: 22) {
            Button { model.musicCommand(.previous) } label: { Image(systemName: "backward.fill").font(.system(size: 18)) }
            Button {
                model.musicCommand(model.playing ? .pause : .play)
                model.playing.toggle()
            } label: {
                ZStack {
                    Circle().fill(Color.white.opacity(0.14)).frame(width: 44, height: 44)
                    Image(systemName: model.playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 18))
                }
            }
            Button { model.musicCommand(.next) } label: { Image(systemName: "forward.fill").font(.system(size: 18)) }
        }
        .buttonStyle(.plain)
        .foregroundColor(.white)
    }
}

// MARK: - 子组件

private extension View {
    /// 场景内容切换时的统一过渡：淡入 + 轻微缩放，避免硬切
    func islandTransition() -> some View {
        self.transition(.opacity.combined(with: .scale(scale: 0.92, anchor: .center)))
    }
}

private struct WaveView: View {
    let animating: Bool
    var body: some View {
        HStack(alignment: .center, spacing: 2.5) {
            ForEach(0..<5) { _ in
                RoundedRectangle(cornerRadius: 2)
                    .frame(width: 3, height: animating ? 14 : 6)
            }
        }
        .animation(.easeInOut(duration: 0.6), value: animating)
    }
}

private struct TrackBar: View {
    let pct: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3).fill(Color.white.opacity(0.18))
                RoundedRectangle(cornerRadius: 3).fill(Color.white)
                    .frame(width: g.size.width * pct)
            }
        }
        .frame(height: 5)
    }
}

private struct ArtworkView: View {
    let image: NSImage?
    let size: CGFloat
    var body: some View {
        if let image = image {
            Image(nsImage: image)
                .resizable()
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
        } else {
            RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 122/255, green: 92/255, blue: 255/255/255),
                                              Color(red: 57/255, green: 192/255, blue: 216/255/255)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: size, height: size)
                .overlay(Text("🎵").font(.system(size: size * 0.5)))
        }
    }
}

private struct AppIconView: View {
    let icon: NSImage?
    let size: CGFloat
    var body: some View {
        if let icon = icon {
            Image(nsImage: icon)
                .resizable()
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
        } else {
            Circle().fill(Color.blue.opacity(0.18)).frame(width: size, height: size)
                .overlay(Text("💬").font(.system(size: size * 0.5)))
        }
    }
}

private struct AvatarView: View {
    var body: some View {
        Circle()
            .fill(LinearGradient(colors: [Color(red: 255/255, green: 154/255, blue: 158/255),
                                          Color(red: 161/255, green: 92/255, blue: 209/255)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(Text("🧑").font(.system(size: 16)))
    }
}

private struct PillButton: View {
    let title: String
    let color: Color
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(color)
                .foregroundColor(color == .orange ? .black : .white)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

private struct RoundButton: View {
    let color: Color
    let system: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Circle().fill(color)
                .frame(width: 52, height: 52)
                .overlay(Image(systemName: system).font(.system(size: 20)).foregroundColor(.white))
        }
        .buttonStyle(.plain)
    }
}

private struct VolumeBar: View {
    let pct: Double
    let height: CGFloat
    let width: CGFloat
    var body: some View {
        let fill = width * max(0, min(1, pct))
        ZStack(alignment: .leading) {
            Capsule().fill(Color.white.opacity(0.18)).frame(width: width, height: height)
            Capsule().fill(Color.white).frame(width: fill, height: height)
        }
        .frame(width: width, height: height)
        .fixedSize()
    }
}

private struct WebcamPreview: NSViewRepresentable {
    let layer: AVCaptureVideoPreviewLayer?

    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        v.wantsLayer = true
        return v
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        nsView.layer?.sublayers?.removeAll()
        guard let layer = layer else { return }
        layer.frame = nsView.bounds
        nsView.layer?.addSublayer(layer)
    }
}
