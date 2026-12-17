import AVFoundation
import CoreImage
import Observation
import UIKit

/// Receives sample buffers off the main thread and rate-limits them.
///
/// Vision is far slower than 30 fps, so the gate delivers at most one frame at
/// a time and no faster than `minimumInterval`. The newest buffer is always
/// retained separately so Freeze Frame can snapshot instantly.
final class FrameGate: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    var onFrame: ((CVPixelBuffer) -> Void)?

    private let lock = NSLock()
    private var inFlight = false
    private var lastDelivery: CFTimeInterval = 0
    private var paused = false
    private var interval: CFTimeInterval = 1.0 / 6.0
    private var latestBuffer: CVPixelBuffer?

    var isPaused: Bool {
        get { lock.withLock { paused } }
        set { lock.withLock { paused = newValue } }
    }

    /// Minimum seconds between delivered frames. Written from the main actor,
    /// read on the capture queue, so it goes through the lock like the rest.
    var minimumInterval: CFTimeInterval {
        get { lock.withLock { interval } }
        set { lock.withLock { interval = newValue } }
    }

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        lock.lock()
        latestBuffer = buffer
        let now = CACurrentMediaTime()
        let shouldDeliver = !paused && !inFlight && (now - lastDelivery) >= interval
        if shouldDeliver {
            inFlight = true
            lastDelivery = now
        }
        lock.unlock()

        guard shouldDeliver else { return }
        onFrame?(buffer)
    }

    /// Consumer calls this when it has finished with the delivered frame.
    func frameProcessed() {
        lock.withLock { inFlight = false }
    }

    func mostRecentBuffer() -> CVPixelBuffer? {
        lock.withLock { latestBuffer }
    }

    func reset() {
        lock.withLock {
            inFlight = false
            lastDelivery = 0
        }
    }
}

/// Wraps the `AVCaptureSession`: permissions, zoom, torch, focus, freeze, and
/// the Vision → preview coordinate conversion.
@Observable
@MainActor
final class CameraController {
    enum Authorization: Equatable {
        case unknown, authorized, denied, restricted
    }

    let session = AVCaptureSession()
    let frameGate = FrameGate()

    private(set) var authorization: Authorization = .unknown
    private(set) var isRunning = false
    private(set) var isConfigured = false
    private(set) var setupError: String?

    var isTorchOn = false
    private(set) var zoomFactor: CGFloat = 1.0
    private(set) var minZoom: CGFloat = 1.0
    private(set) var maxZoom: CGFloat = 8.0
    /// `videoZoomFactor` that corresponds to the main ("1×") lens.
    ///
    /// On a virtual device such as the 15 Pro Max triple camera, factor 1.0 is
    /// the *ultra-wide* lens, which would start the app at 0.5× with text far
    /// too small to read. The first switch-over factor is the main camera, so
    /// that becomes both the starting point and the lower bound for pinch.
    private(set) var baseZoom: CGFloat = 1.0

    /// Zoom relative to the main lens, which is what the user expects to read.
    var relativeZoom: CGFloat { baseZoom > 0 ? zoomFactor / baseZoom : zoomFactor }

    private let sessionQueue = DispatchQueue(label: "com.dansklens.session")
    private let videoQueue = DispatchQueue(label: "com.dansklens.video", qos: .userInitiated)
    private let videoOutput = AVCaptureVideoDataOutput()
    private var device: AVCaptureDevice?
    private weak var previewLayer: AVCaptureVideoPreviewLayer?
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    // MARK: - Lifecycle

    func requestAccess() async {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            authorization = .authorized
        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            authorization = granted ? .authorized : .denied
        case .denied:
            authorization = .denied
        case .restricted:
            authorization = .restricted
        @unknown default:
            authorization = .denied
        }
    }

    func configure() {
        guard !isConfigured, authorization == .authorized else { return }
        isConfigured = true

        let output = videoOutput
        let gate = frameGate
        let captureSession = session
        let bufferQueue = videoQueue

        sessionQueue.async { [weak self] in
            captureSession.beginConfiguration()
            captureSession.sessionPreset = .hd1920x1080

            guard let camera = Self.bestCamera() else {
                captureSession.commitConfiguration()
                Task { @MainActor in self?.setupError = "No usable rear camera was found." }
                return
            }

            do {
                let input = try AVCaptureDeviceInput(device: camera)
                guard captureSession.canAddInput(input) else { throw CameraSetupError.cannotAddInput }
                captureSession.addInput(input)
            } catch {
                captureSession.commitConfiguration()
                Task { @MainActor in self?.setupError = error.localizedDescription }
                return
            }

            output.videoSettings = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ]
            output.alwaysDiscardsLateVideoFrames = true
            output.setSampleBufferDelegate(gate, queue: bufferQueue)
            if captureSession.canAddOutput(output) {
                captureSession.addOutput(output)
            }

            // Portrait-locked app: rotate the buffers so Vision sees them
            // upright and normalised boxes line up with the preview.
            if let connection = output.connection(with: .video) {
                if connection.isVideoRotationAngleSupported(90) {
                    connection.videoRotationAngle = 90
                }
                connection.isVideoMirrored = false
            }

            captureSession.commitConfiguration()
            Self.tuneForTextCapture(camera)

            // Start on the main lens, not the ultra-wide.
            let base = Self.mainLensZoomFactor(for: camera)
            do {
                try camera.lockForConfiguration()
                camera.videoZoomFactor = base
                camera.unlockForConfiguration()
            } catch { }
            let limits = (
                base: base,
                min: Swift.max(camera.minAvailableVideoZoomFactor, base),
                max: Swift.min(camera.maxAvailableVideoZoomFactor, base * 8.0)
            )
            Task { @MainActor in
                self?.device = camera
                self?.baseZoom = limits.base
                self?.minZoom = limits.min
                self?.maxZoom = limits.max
                self?.zoomFactor = camera.videoZoomFactor
            }
        }
    }

    func start() {
        guard authorization == .authorized else { return }
        let captureSession = session
        sessionQueue.async { [weak self] in
            if !captureSession.isRunning { captureSession.startRunning() }
            Task { @MainActor in
                self?.frameGate.reset()
                self?.isRunning = captureSession.isRunning
            }
        }
    }

    func stop() {
        let captureSession = session
        sessionQueue.async { [weak self] in
            if captureSession.isRunning { captureSession.stopRunning() }
            Task { @MainActor in self?.isRunning = false }
        }
        setTorch(on: false)
    }

    // MARK: - Preview

    func attach(previewLayer layer: AVCaptureVideoPreviewLayer) {
        previewLayer = layer
        layer.session = session
        layer.videoGravity = .resizeAspectFill
        if let connection = layer.connection, connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }
    }

    /// Vision's normalised rect (origin bottom-left) → preview view coordinates,
    /// honouring `resizeAspectFill` cropping. Returns nil before the layer exists.
    func viewRect(forVisionBox box: CGRect) -> CGRect? {
        guard let previewLayer else { return nil }
        let metadataRect = CGRect(
            x: box.minX,
            y: 1 - box.maxY,
            width: box.width,
            height: box.height
        )
        let converted = previewLayer.layerRectConverted(fromMetadataOutputRect: metadataRect)
        guard converted.width.isFinite, converted.height.isFinite else { return nil }
        return converted
    }

    // MARK: - Controls

    func setTorch(on: Bool) {
        guard let device, device.hasTorch, device.isTorchAvailable else { return }
        do {
            try device.lockForConfiguration()
            device.torchMode = on ? .on : .off
            if on { try? device.setTorchModeOn(level: 0.75) }
            device.unlockForConfiguration()
            isTorchOn = on
        } catch {
            isTorchOn = false
        }
    }

    func toggleTorch() { setTorch(on: !isTorchOn) }

    func setZoom(_ factor: CGFloat) {
        guard let device else { return }
        let clamped = max(minZoom, min(maxZoom, factor))
        do {
            try device.lockForConfiguration()
            device.videoZoomFactor = clamped
            device.unlockForConfiguration()
            zoomFactor = clamped
        } catch { }
    }

    func rampZoom(by scale: CGFloat, from base: CGFloat) {
        setZoom(base * scale)
    }

    /// Tap-to-focus, in preview view coordinates.
    func focus(atViewPoint point: CGPoint) {
        guard let device, let previewLayer else { return }
        let devicePoint = previewLayer.captureDevicePointConverted(fromLayerPoint: point)
        do {
            try device.lockForConfiguration()
            if device.isFocusPointOfInterestSupported {
                device.focusPointOfInterest = devicePoint
                device.focusMode = device.isFocusModeSupported(.autoFocus) ? .autoFocus : .continuousAutoFocus
            }
            if device.isExposurePointOfInterestSupported {
                device.exposurePointOfInterest = devicePoint
                device.exposureMode = device.isExposureModeSupported(.autoExpose) ? .autoExpose : .continuousAutoExposure
            }
            device.unlockForConfiguration()
        } catch { }
    }

    // MARK: - Freeze frame

    /// Snapshot of the most recent camera frame, already upright.
    func snapshot() -> UIImage? {
        guard let buffer = frameGate.mostRecentBuffer() else { return nil }
        let ciImage = CIImage(cvPixelBuffer: buffer)
        guard let cgImage = ciContext.createCGImage(ciImage, from: ciImage.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }

    func cgSnapshot() -> CGImage? {
        guard let buffer = frameGate.mostRecentBuffer() else { return nil }
        let ciImage = CIImage(cvPixelBuffer: buffer)
        return ciContext.createCGImage(ciImage, from: ciImage.extent)
    }

    // MARK: - Helpers

    private enum CameraSetupError: LocalizedError {
        case cannotAddInput
        var errorDescription: String? { "The camera input could not be added to the capture session." }
    }

    /// Prefer the triple camera on 15 Pro Max so pinch-to-zoom can cross lenses,
    /// then dual-wide, then plain wide.
    nonisolated private static func bestCamera() -> AVCaptureDevice? {
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInTripleCamera, .builtInDualWideCamera, .builtInWideAngleCamera],
            mediaType: .video,
            position: .back
        )
        return discovery.devices.first
    }

    /// The `videoZoomFactor` at which a virtual device hands over from the
    /// ultra-wide to the main camera; 1.0 for a plain single-lens device.
    nonisolated private static func mainLensZoomFactor(for device: AVCaptureDevice) -> CGFloat {
        guard !device.constituentDevices.isEmpty,
              let first = device.virtualDeviceSwitchOverVideoZoomFactors.first
        else { return 1.0 }
        return max(1.0, CGFloat(truncating: first))
    }

    /// Close-range continuous autofocus is what makes fine print legible.
    nonisolated private static func tuneForTextCapture(_ device: AVCaptureDevice) {
        do {
            try device.lockForConfiguration()
            if device.isFocusModeSupported(.continuousAutoFocus) {
                device.focusMode = .continuousAutoFocus
            }
            if device.isAutoFocusRangeRestrictionSupported {
                device.autoFocusRangeRestriction = .near
            }
            if device.isExposureModeSupported(.continuousAutoExposure) {
                device.exposureMode = .continuousAutoExposure
            }
            if device.isSmoothAutoFocusSupported {
                device.isSmoothAutoFocusEnabled = true
            }
            device.unlockForConfiguration()
        } catch { }
    }
}
