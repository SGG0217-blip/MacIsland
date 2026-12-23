import Foundation
import EventKit

/// 读取今日日历日程（EventKit，公开框架，macOS 13 可用）。
/// 首次启动需在系统授权弹窗中允许访问日历；未授权时不返回日程。
final class CalendarManager {

    private let store = EKEventStore()
    var onUpdate: (([CalEvent]) -> Void)?
    private var changeObserver: NSObjectProtocol?

    func start() {
        // 监听日历日程增删改，变更后自动重新读取（对齐 Boring Notch 的 EKEventStoreChanged）
        changeObserver = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged, object: nil, queue: .main) { [weak self] _ in
            self?.reload()
        }

        let status = EKEventStore.authorizationStatus(for: .event)
        Self.calLog("start authorization=\(status.rawValue)")
        switch status {
        case .notDetermined:
            store.requestAccess(to: .event) { [weak self] granted, err in
                Self.calLog("requestAccess granted=\(granted) err=\(String(describing: err))")
                if granted { self?.reload() }
            }
        case .authorized:
            reload()
        default:
            break
        }
    }

    private func reload() {
        let cal = Calendar.current
        let start = cal.startOfDay(for: Date())
        let end = cal.date(byAdding: .day, value: 1, to: start)!
        let pred = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        let events = store.events(matching: pred)
            .map { CalEvent(id: $0.eventIdentifier, title: $0.title, start: $0.startDate, end: $0.endDate) }
            .sorted { $0.start < $1.start }
        Self.calLog("reload events=\(events.count)")
        DispatchQueue.main.async { [weak self] in
            self?.onUpdate?(events)
        }
    }

    private static func calLog(_ msg: String) {
        let line = "\(Date()): \(msg)\n"
        guard let data = line.data(using: .utf8) else { return }
        let url = URL(fileURLWithPath: "/tmp/macisland_cal.log")
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(data); h.closeFile()
        } else { try? data.write(to: url) }
    }
}
