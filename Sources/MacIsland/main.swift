import AppKit

// 单实例保护：已有一个 MacIsland 在运行时，再次启动直接退出，避免多进程并发导致画面卡住。
let myBundleID = Bundle.main.bundleIdentifier ?? "com.macisland.app"
let myPid = ProcessInfo.processInfo.processIdentifier
let alreadyRunning = NSWorkspace.shared.runningApplications.contains {
    $0.bundleIdentifier == myBundleID && $0.processIdentifier != myPid
}
if alreadyRunning {
    exit(0)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)

let delegate = AppDelegate()
app.delegate = delegate

app.run()
