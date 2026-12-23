import AVFoundation
import AppKit
import SwiftUI

/// 摄像头预览（AVFoundation，公开框架，macOS 13 可用）。
/// 参考 Boring Notch 的 WebcamManager，精简为单会话 + 预览层。
final class WebcamManager: NSObject, ObservableObject {
    static let shared = WebcamManager()

    @Published var previewLayer: AVCaptureVideoPreviewLayer?
    @Published var isRunning = false
    @Published var authorized = false

    private var session: AVCaptureSession?
    private let sessionQueue = DispatchQueue(label: "MacIsland.WebcamManager.SessionQueue", qos: .userInitiated)

    private override init() {
        super.init()
        authorized = AVCaptureDevice.authorizationStatus(for: .video) == .authorized
        NotificationCenter.default.addObserver(self, selector: #selector(deviceWasConnected), name: .AVCaptureDeviceWasConnected, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(deviceWasDisconnected), name: .AVCaptureDeviceWasDisconnected, object: nil)
    }

    @objc private func deviceWasConnected() {
        Self.wcLog("camera connected")
        if session == nil { configureSession() }
    }

    @objc private func deviceWasDisconnected() {
        Self.wcLog("camera disconnected")
        stop()
    }

    func start() {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        Self.wcLog("start authorization=\(status.rawValue)")
        switch status {
        case .authorized:
            configureSession()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] ok in
                Self.wcLog("requestAccess granted=\(ok)")
                DispatchQueue.main.async { self?.authorized = ok }
                if ok { self?.configureSession() }
            }
        default:
            break
        }
    }

    private func configureSession() {
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            let session = AVCaptureSession()
            guard let device = AVCaptureDevice.default(for: .video) else {
                Self.wcLog("configure: no default video device")
                return
            }
            Self.wcLog("device=\(device.localizedName)")
            guard let input = try? AVCaptureDeviceInput(device: device) else {
                Self.wcLog("configure: device input failed")
                return
            }
            session.addInput(input)

            let layer = AVCaptureVideoPreviewLayer(session: session)
            session.startRunning()
            DispatchQueue.main.async {
                self.previewLayer = layer
                self.isRunning = session.isRunning
            }
            Self.wcLog("session started running=\(session.isRunning)")
            self.session = session
        }
    }

    private static func wcLog(_ msg: String) {
        let line = "\(Date()): \(msg)\n"
        guard let data = line.data(using: .utf8) else { return }
        let url = URL(fileURLWithPath: "/tmp/macisland_wc.log")
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(data); h.closeFile()
        } else { try? data.write(to: url) }
    }

    func stop() {
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            self.session?.stopRunning()
            self.session = nil
            DispatchQueue.main.async {
                self.previewLayer = nil
                self.isRunning = false
            }
        }
    }
}
