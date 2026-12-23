import Foundation

/// 轮询内屏亮度（IOKit 公开函数），变化由模型判断是否弹 HUD。
final class BrightnessManager {

    var onUpdate: ((Double) -> Void)?

    private var timer: Timer?

    /// 由 bright_bridge.c 提供
    @_silgen_name("island_read_brightness")
    private static func readBrightness() -> Double

    func start() {
        poll()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.poll()
        }
    }

    private func poll() {
        let b = Self.readBrightness()
        guard b >= 0 else { return }
        DispatchQueue.main.async { [weak self] in
            self?.onUpdate?(b)
        }
    }
}
