import Foundation
import AVFoundation
import CoreImage
import CoreGraphics
import Vision
import OrbPaneCore

public struct PiPRenderConfig: Equatable, Sendable {
    public let shape: PiPShape
    public let backgroundMode: PiPBackgroundMode
    public let solidColorHex: String

    public init(shape: PiPShape, backgroundMode: PiPBackgroundMode, solidColorHex: String) {
        self.shape = shape
        self.backgroundMode = backgroundMode
        self.solidColorHex = solidColorHex
    }
}

private final class PiPFrameStore: @unchecked Sendable {
    private let lock = NSLock()
    private var latestCIImage: CIImage?
    private var config: PiPRenderConfig

    init(config: PiPRenderConfig) {
        self.config = config
    }

    func updateConfig(_ newConfig: PiPRenderConfig) {
        lock.lock()
        config = newConfig
        lock.unlock()
    }

    func currentConfig() -> PiPRenderConfig {
        lock.lock()
        let c = config
        lock.unlock()
        return c
    }

    func storeCIImage(_ image: CIImage?) {
        lock.lock()
        latestCIImage = image
        lock.unlock()
    }

    func snapshotCIImage() -> CIImage? {
        lock.lock()
        let img = latestCIImage
        lock.unlock()
        return img
    }
}

private final class CameraFrameDelegate: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false, .cacheIntermediates: false])
    private let frameStore: PiPFrameStore
    private let onPreviewCGImage: @Sendable (CGImage) -> Void

    init(frameStore: PiPFrameStore, onPreviewCGImage: @escaping @Sendable (CGImage) -> Void) {
        self.frameStore = frameStore
        self.onPreviewCGImage = onPreviewCGImage
    }

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let config = frameStore.currentConfig()

        // Mirror horizontally so presenter sees natural webcam orientation
        let rawCamera = CIImage(cvPixelBuffer: pixelBuffer)
        let mirrored = rawCamera.oriented(.upMirrored)
        let extent = mirrored.extent

        // Square-crop from center for clean circular / rounded-rect bubble framing
        let side = min(extent.width, extent.height)
        let cropRect = CGRect(
            x: extent.midX - side / 2.0,
            y: extent.midY - side / 2.0,
            width: side,
            height: side
        )
        let squareCamera = mirrored
            .cropped(to: cropRect)
            .transformed(by: CGAffineTransform(translationX: -cropRect.origin.x, y: -cropRect.origin.y))
        let squareBounds = CGRect(x: 0, y: 0, width: side, height: side)

        let segmented: CIImage
        switch config.backgroundMode {
        case .originalCamera:
            segmented = squareCamera

        case .transparentPersonOnly, .solidColor:
            if let maskCI = generatePersonMask(from: pixelBuffer, targetCrop: cropRect, targetSize: side) {
                let background: CIImage
                if config.backgroundMode == .transparentPersonOnly {
                    background = CIImage.empty().cropped(to: squareBounds)
                } else {
                    let rgba = RGBAColor(hex: config.solidColorHex) ?? RGBAColor(r: 0, g: 0, b: 0)
                    background = CIImage(color: CIColor(red: rgba.r, green: rgba.g, blue: rgba.b, alpha: 1.0))
                        .cropped(to: squareBounds)
                }
                segmented = squareCamera.applyingFilter("CIBlendWithMask", parameters: [
                    kCIInputBackgroundImageKey: background,
                    kCIInputMaskImageKey: maskCI
                ]).cropped(to: squareBounds)
            } else {
                segmented = squareCamera
            }
        }

        let clipped = applyShapeMask(to: segmented, bounds: squareBounds, shape: config.shape)
        frameStore.storeCIImage(clipped)

        if let cg = ciContext.createCGImage(clipped, from: squareBounds) {
            onPreviewCGImage(cg)
        }
    }

    private func generatePersonMask(from pixelBuffer: CVPixelBuffer, targetCrop: CGRect, targetSize: CGFloat) -> CIImage? {
        let request = VNGeneratePersonSegmentationRequest()
        request.qualityLevel = .balanced
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8

        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .upMirrored, options: [:])
        do {
            try handler.perform([request])
            guard let maskBuffer = request.results?.first?.pixelBuffer else { return nil }
            let maskCI = CIImage(cvPixelBuffer: maskBuffer)
            let rawWidth = CGFloat(CVPixelBufferGetWidth(pixelBuffer))
            let rawHeight = CGFloat(CVPixelBufferGetHeight(pixelBuffer))
            let scaleX = rawWidth / max(maskCI.extent.width, 1)
            let scaleY = rawHeight / max(maskCI.extent.height, 1)
            let upscaled = maskCI.transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
            return upscaled
                .cropped(to: targetCrop)
                .transformed(by: CGAffineTransform(translationX: -targetCrop.origin.x, y: -targetCrop.origin.y))
        } catch {
            return nil
        }
    }

    private func applyShapeMask(to image: CIImage, bounds: CGRect, shape: PiPShape) -> CIImage {
        let dim = Int(max(bounds.width, 1))
        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let ctx = CGContext(
            data: nil,
            width: dim,
            height: dim,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return image
        }

        ctx.setFillColor(gray: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: dim, height: dim))

        ctx.setFillColor(gray: 1, alpha: 1)
        let rect = CGRect(x: 0, y: 0, width: dim, height: dim)
        switch shape {
        case .circle:
            ctx.fillEllipse(in: rect)
        case .roundedRectangle:
            ctx.fill(rect)
        }

        guard let maskCG = ctx.makeImage() else { return image }
        let maskCI = CIImage(cgImage: maskCG)
        return image.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: CIImage.empty().cropped(to: bounds),
            kCIInputMaskImageKey: maskCI
        ]).cropped(to: bounds)
    }
}

private struct UncheckedCaptureSessionBox: @unchecked Sendable {
    let session: AVCaptureSession
}

@MainActor
public final class WebcamPiPEngine: ObservableObject {
    @Published public private(set) var isRunning: Bool = false
    @Published public private(set) var previewImage: CGImage?
    @Published public private(set) var cameraErrorMessage: String?

    private let sessionQueue = DispatchQueue(label: "com.crispvanelabs.orbpane.camera", qos: .userInitiated, autoreleaseFrequency: .workItem)
    private let frameStore: PiPFrameStore
    private var captureSession: AVCaptureSession?
    private var delegate: CameraFrameDelegate?
    private var isStarting = false
    private var stopRequestedWhileStarting = false

    public init(initialSettings: AppSettings = AppSettings()) {
        self.frameStore = PiPFrameStore(
            config: PiPRenderConfig(
                shape: initialSettings.pipShape,
                backgroundMode: initialSettings.pipBackgroundMode,
                solidColorHex: initialSettings.pipSolidColorHex
            )
        )
    }

    public func syncConfig(from settings: AppSettings) {
        frameStore.updateConfig(
            PiPRenderConfig(
                shape: settings.pipShape,
                backgroundMode: settings.pipBackgroundMode,
                solidColorHex: settings.pipSolidColorHex
            )
        )
    }

    public nonisolated func latestCompositorCIImage() -> CIImage? {
        frameStore.snapshotCIImage()
    }

    public func start() async {
        if isStarting {
            stopRequestedWhileStarting = false
            return
        }
        guard !isRunning else { return }
        // The permission prompt suspends this method. Without the flag, a second caller would create a
        // second capture session, and the first could never be stopped (camera light stays on).
        isStarting = true
        stopRequestedWhileStarting = false
        defer { isStarting = false }
        cameraErrorMessage = nil

        let status = AVCaptureDevice.authorizationStatus(for: .video)
        if status == .notDetermined {
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            guard granted else {
                cameraErrorMessage = "Camera permission denied. Enable OrbPane under System Settings → Privacy & Security → Camera."
                return
            }
        } else if status != .authorized {
            cameraErrorMessage = "Camera permission denied. Enable OrbPane under System Settings → Privacy & Security → Camera."
            return
        }

        guard !stopRequestedWhileStarting else { return }

        guard let device = AVCaptureDevice.default(for: .video) else {
            cameraErrorMessage = "No webcam detected on this Mac."
            return
        }

        let session = AVCaptureSession()
        session.beginConfiguration()
        var didCommit = false
        defer {
            if !didCommit {
                session.commitConfiguration()
            }
        }
        session.sessionPreset = .vga640x480

        do {
            let input = try AVCaptureDeviceInput(device: device)
            guard session.canAddInput(input) else {
                cameraErrorMessage = "Could not attach camera input."
                return
            }
            session.addInput(input)
        } catch {
            cameraErrorMessage = "Camera setup failed: \(error.localizedDescription)"
            return
        }

        let output = AVCaptureVideoDataOutput()
        output.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ]
        output.alwaysDiscardsLateVideoFrames = true

        let camDelegate = CameraFrameDelegate(frameStore: frameStore) { [weak self] cgImg in
            Task { @MainActor [weak self] in
                guard let self, self.isRunning else { return }
                self.previewImage = cgImg
            }
        }
        output.setSampleBufferDelegate(camDelegate, queue: sessionQueue)

        guard session.canAddOutput(output) else {
            cameraErrorMessage = "Could not attach camera video output."
            return
        }
        session.addOutput(output)
        didCommit = true
        session.commitConfiguration()

        self.delegate = camDelegate
        self.captureSession = session
        self.isRunning = true

        let sessionBox = UncheckedCaptureSessionBox(session: session)
        sessionQueue.async {
            sessionBox.session.startRunning()
        }
    }

    public func stop() {
        if isStarting { stopRequestedWhileStarting = true }
        guard isRunning || captureSession != nil else { return }
        let sessionBox = captureSession.map(UncheckedCaptureSessionBox.init)
        captureSession = nil
        delegate = nil
        isRunning = false
        previewImage = nil
        frameStore.storeCIImage(nil)
        sessionQueue.async { [frameStore] in
            sessionBox?.session.stopRunning()
            frameStore.storeCIImage(nil) // A frame already in flight may have been stored after stop()
        }
    }
}
