# MacIsland

在 macOS 屏幕顶部菜单栏下方复刻 iPhone 灵动岛（Dynamic Island）的悬浮岛应用。通知、音乐、音量、亮度、电池/充电、日历、摄像头、蓝牙耳机等系统信息自动上岛，点击展开 / 收起，带弹簧过渡动画。

> 状态：个人学习与演示项目，WIP。当前在 macOS 13（Intel x86_64）上编译验证。

## 功能特性

- **通知上岛**：直读本地通知库，带来源 App 图标、标题与正文；可开启"只进岛"，关闭桌面原生横幅。
- **音乐**：读取 Now Playing（标题、艺人、封面），支持播放 / 暂停 / 上一首 / 下一首。
- **音量 / 亮度 HUD**：调节时瞬时弹出，稍后自动缩回。
- **电池 / 充电**：电量、是否充电、是否插电。
- **日历**：今日日程。
- **摄像头**：岛上实时预览画面。
- **蓝牙耳机**：连接 AirPods / Beats 后短暂展示左右耳 / 充电盒电量，数秒后自动缩回，不常驻。
- **演示场景**：计时器、来电、录音等内置演示样式。
- **场景调度**：通知、来电为高优先级，不被音乐 / 耳机等低优场景抢占。
- **交互动画**：容器弹簧插值、场景交叉淡入缩放、封面几何过渡。

## 环境要求

- macOS 13.0 及以上
- Xcode Command Line Tools（`xcode-select --install`）
- 当前为 Intel x86_64 构建；Apple Silicon 需按本机架构重新编译

## 快速开始

### 构建

```bash
./build.sh
```

脚本会先用 `clang` 编译亮度读取的 C 桥接，再用 `swiftc` 编译并链接 SwiftUI / AppKit 应用，产物在 `build/MacIsland.app`，并以本地自签证书签名。

### 运行

```bash
open build/MacIsland.app
```

应用为辅助应用（`LSUIElement`），不出现在 Dock；菜单栏右侧出现小圆点图标，屏幕顶部出现待机胶囊。

### 运行自测

```bash
swiftc -sdk "$(xcode-select -p)/SDKs/MacOSX.sdk" -target x86_64-apple-macos13.0 -Onone \
  Sources/MacIsland/*.swift test/main.swift build/bright_bridge.o \
  -framework AppKit -framework SwiftUI -framework Combine -framework AVFoundation \
  -framework ApplicationServices -framework IOKit -framework CoreAudio -framework EventKit \
  -framework CoreFoundation -framework IOBluetooth -lsqlite3 -o test/island_test
./test/island_test
```

> 编译自测时需排除业务入口 `Sources/MacIsland/main.swift`（`test/main.swift` 已作为入口）。

## 项目结构

```
MacIsland/
├── Sources/MacIsland/
│   ├── main.swift              # 入口、单实例保护
│   ├── AppDelegate.swift       # 菜单栏图标、菜单、窗口装配
│   ├── IslandModel.swift       # 场景状态、调度优先级、演示数据
│   ├── IslandView.swift         # 紧凑 / 展开视图与动画
│   ├── NotificationSource.swift# AX 通知中心读取
│   ├── NotifDBReader.swift     # 本地通知库直读、去重、图标映射
│   ├── BannerController.swift   # 横幅位域开关（只进岛）
│   ├── NowPlayingReader.swift   # MediaRemote 播放信息与远程命令
│   ├── VolumeManager.swift     # 音量 / 静音 HUD
│   ├── BrightnessManager.swift  # 屏幕亮度 HUD
│   ├── BatteryManager.swift     # 电池 / 充电状态
│   ├── CalendarManager.swift    # 今日日程
│   ├── WebcamManager.swift     # 摄像头预览
│   ├── BudsManager.swift        # 蓝牙耳机连接判定与电量
│   └── bright_bridge.c          # IOKit 亮度读取 C 桥接
├── test/main.swift             # 进程内自测
├── build.sh                     # 本地直编构建脚本
└── Info.plist
```

## 权限与授权

首次使用需要在「系统设置 → 隐私与安全性」中允许：

- **辅助功能**：读取通知中心、界面交互。
- **日历**：读取今日日程。
- **摄像头**：岛上预览。
- **通知**：在通知设置中允许对应 App 通知，岛上才能读到消息。

更换应用签名后，授权可能需要重新勾选。

## 已知限制

- 部分第三方播放器（如 QQ 音乐）只上报播放信息，不响应远程控制按钮。
- 耳机佩戴检测、降噪模式、入耳检测无公开系统接口，暂不支持。
- 倒计时为本地自包含计时，不与 macOS 时钟 App 双向同步。
- 未内置开机自启；可在「系统设置 → 通用 → 登录项」手动添加。
- 耳机电量来自 `system_profiler` 解析，耳/盒在盒中或盒睡眠时对应字段可能缺省。

## 调试场景

命令行可直接打开指定场景预览：

```bash
open build/MacIsland.app --args <scene>
```

`<scene>` 可选：`idle`、`music`、`timer`、`call`、`charge`、`buds`、`record`、`notification`、`volume`、`brightness`、`calendar`、`webcam`。

## 参考项目

- [Boring Notch](https://github.com/TheBoredTeam/boring.notch)：Notch 交互与动画取值参考。

## 许可

见 [LICENSE](LICENSE)。
