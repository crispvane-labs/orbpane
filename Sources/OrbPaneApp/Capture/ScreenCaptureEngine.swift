import Foundation
import AppKit
import ScreenCaptureKit
import CoreMedia
import CoreImage
import CoreVideo
import OrbPaneCore

public struct CapturableDisplayInfo: Identifiable, Hashable, Sendable {
    public let id: CGDirectDisplayID
    public let label: String
    public let width: Int
    public let height: Int
}

public struct CapturableWindowInfo: Identifiable, Hashable, Sendable {
    public let id: CGWindowID
    public let title: String
    public let appName: String
    public let displayLabel: String

    public init(id: CGWindowID, title: String, appName: String, displayLabel: String) {
        self.id = id
        self.title = title
        self.appName = appName
        self.displayLabel = displayLabel
    }
}

private final class LiveCompositorStateBox: @unchecked Sendable {
    private let lock = NSLock()
    private var virtualPointerEnabled: Bool
    private var virtualPointerScale: Double
    private var virtualPointerColorHex: String
    private var virtualPointerOutlineColorHex: String
    private var virtualPointerClickRingColorHex: String
    private var captureGlobalRect: CGRect
    private var mouseGlobalLocation: CGPoint = .zero
    private var isMousePressed: Bool = false
    private var clickRingEvents: [(globalLocation: CGPoint, startTime: TimeInterval)] = []
    private var keystrokeHUDTokens: [String] = []
    private var keystrokeHUDOpacity: Double = 0.0
    private var keystrokeHUDNormalizedX: Double
    private var keystrokeHUDNormalizedY: Double
    private var keystrokeHUDScale: Double
    private var pipEnabled: Bool
    private var pipNormalizedRect: NormalizedPiPRect
    private var pipIsCustomPositioned: Bool
    /// True while recording Studio Canvas, whose window already shows its own bubble.
    private let pipSuppressed: Bool
    private let pipImageProvider: @Sendable () -> CIImage?

    init(
        virtualPointerEnabled: Bool,
        virtualPointerScale: Double,
        virtualPointerColorHex: String,
        virtualPointerOutlineColorHex: String,
        virtualPointerClickRingColorHex: String,
        captureGlobalRect: CGRect,
        keystrokeHUDNormalizedX: Double = KeystrokeHUDPlacementMath.defaultNormalizedX,
        keystrokeHUDNormalizedY: Double = KeystrokeHUDPlacementMath.defaultNormalizedY,
        keystrokeHUDScale: Double = 1.0,
        pipEnabled: Bool,
        pipNormalizedRect: NormalizedPiPRect,
        pipIsCustomPositioned: Bool,
        pipSuppressed: Bool,
        pipImageProvider: @escaping @Sendable () -> CIImage?
    ) {
        self.virtualPointerEnabled = virtualPointerEnabled
        self.virtualPointerScale = virtualPointerScale
        self.virtualPointerColorHex = virtualPointerColorHex
        self.virtualPointerOutlineColorHex = virtualPointerOutlineColorHex
        self.virtualPointerClickRingColorHex = virtualPointerClickRingColorHex
        self.captureGlobalRect = captureGlobalRect
        self.keystrokeHUDNormalizedX = keystrokeHUDNormalizedX
        self.keystrokeHUDNormalizedY = keystrokeHUDNormalizedY
        self.keystrokeHUDScale = keystrokeHUDScale
        self.pipSuppressed = pipSuppressed
        self.pipEnabled = pipEnabled && !pipSuppressed
        self.pipNormalizedRect = pipNormalizedRect
        self.pipIsCustomPositioned = pipIsCustomPositioned
        self.pipImageProvider = pipImageProvider
    }

    func updatePointer(location: CGPoint, isPressed: Bool, now: TimeInterval = Date().timeIntervalSinceReferenceDate) {
        lock.lock()
        let wasPressed = isMousePressed
        mouseGlobalLocation = location
        isMousePressed = isPressed
        if isPressed && !wasPressed {
            clickRingEvents.append((globalLocation: location, startTime: now))
            if clickRingEvents.count > 24 {
                clickRingEvents.removeFirst(clickRingEvents.count - 24)
            }
        }
        lock.unlock()
    }

    func updateStyle(enabled: Bool, scale: Double, colorHex: String, outlineColorHex: String, clickRingColorHex: String) {
        lock.lock()
        virtualPointerEnabled = enabled
        virtualPointerScale = scale
        virtualPointerColorHex = colorHex
        virtualPointerOutlineColorHex = outlineColorHex
        virtualPointerClickRingColorHex = clickRingColorHex
        lock.unlock()
    }

    func updateKeystrokeHUD(tokens: [String], opacity: Double) {
        lock.lock()
        keystrokeHUDTokens = tokens
        keystrokeHUDOpacity = opacity
        lock.unlock()
    }

    func updateKeystrokeHUDPosition(normalizedX: Double, normalizedY: Double, scale: Double? = nil) {
        lock.lock()
        keystrokeHUDNormalizedX = normalizedX
        keystrokeHUDNormalizedY = normalizedY
        if let scale {
            keystrokeHUDScale = scale
        }
        lock.unlock()
    }

    func updatePiP(enabled: Bool, normalizedRect: NormalizedPiPRect, isCustomPositioned: Bool) {
        lock.lock()
        pipEnabled = enabled && !pipSuppressed
        pipNormalizedRect = normalizedRect
        pipIsCustomPositioned = isCustomPositioned
        lock.unlock()
    }

    func snapshot() -> CompositorFrameState {
        let now = Date().timeIntervalSinceReferenceDate
        lock.lock()
        let enabled = virtualPointerEnabled
        let scale = virtualPointerScale
        let colorHex = virtualPointerColorHex
        let outlineColorHex = virtualPointerOutlineColorHex
        let clickRingColorHex = virtualPointerClickRingColorHex
        let captureRect = captureGlobalRect
        let mouseLoc = mouseGlobalLocation
        let pressed = isMousePressed
        clickRingEvents.removeAll { (now - $0.startTime) >= ClickRingAnimationMath.durationSeconds }
        let rawRings = clickRingEvents
        let hudTokens = keystrokeHUDTokens
        let hudOpacity = keystrokeHUDOpacity
        let hudNormX = keystrokeHUDNormalizedX
        let hudNormY = keystrokeHUDNormalizedY
        let hudScale = keystrokeHUDScale
        let isPiPEnabled = pipEnabled
        let pipRect = pipNormalizedRect
        let isCustomPiP = pipIsCustomPositioned
        lock.unlock()

        let normalized = PointerCoordinateMapper.normalizedTopLeftPoint(
            mouseGlobalLocation: mouseLoc,
            captureGlobalRect: captureRect
        )
        let activeRings: [ActiveClickRing] = rawRings.compactMap { event in
            guard let progress = ClickRingAnimationMath.progress(elapsedSeconds: now - event.startTime),
                  let clickNorm = PointerCoordinateMapper.normalizedTopLeftPoint(
                      mouseGlobalLocation: event.globalLocation,
                      captureGlobalRect: captureRect
                  ) else {
                return nil
            }
            return ActiveClickRing(normalizedTopLeft: clickNorm, progress: progress)
        }
        let pipBox: UncheckedCIImageBox? = isPiPEnabled ? pipImageProvider().map(UncheckedCIImageBox.init) : nil
        return CompositorFrameState(
            virtualPointerEnabled: enabled,
            virtualPointerScale: scale,
            virtualPointerColorHex: colorHex,
            virtualPointerOutlineColorHex: outlineColorHex,
            virtualPointerClickRingColorHex: clickRingColorHex,
            normalizedPointerTopLeft: normalized,
            isMousePressed: pressed,
            activeClickRings: activeRings,
            keystrokeHUDTokens: hudTokens,
            keystrokeHUDOpacity: hudOpacity,
            keystrokeHUDNormalizedX: hudNormX,
            keystrokeHUDNormalizedY: hudNormY,
            keystrokeHUDScale: hudScale,
            pipEnabled: isPiPEnabled,
            pipNormalizedRect: pipRect,
            pipIsCustomPositioned: isCustomPiP,
            pipImageBox: pipBox
        )
    }
}

/// Thread-safe multi-display frame stitcher that composites live ScreenCaptureKit slices from
/// 2 or more connected displays into a single unified BGRA `CVPixelBuffer` matching `captureGlobalRect`.
private final class MultiDisplayFrameStitcher: @unchecked Sendable {
    private let lock = NSLock()
    private let canvasSize: CGSize
    private let slices: [MultiDisplayRegionSlice]
    private var latestBuffers: [Int: CVPixelBuffer] = [:]
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private var pool: CVPixelBufferPool?

    init(canvasSize: CGSize, slices: [MultiDisplayRegionSlice]) {
        self.canvasSize = canvasSize
        self.slices = slices
        let attrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: max(2, Int(canvasSize.width)),
            kCVPixelBufferHeightKey as String: max(2, Int(canvasSize.height)),
            kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]
        ]
        var createdPool: CVPixelBufferPool?
        CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attrs as CFDictionary, &createdPool)
        self.pool = createdPool
    }

    func updateSlice(_ sliceIndex: Int, pixelBuffer: CVPixelBuffer) {
        lock.lock()
        latestBuffers[sliceIndex] = pixelBuffer
        lock.unlock()
    }

    func stitchFrame() -> CVPixelBuffer? {
        guard let pool else { return nil }
        lock.lock()
        let snapshot = latestBuffers
        lock.unlock()
        guard !snapshot.isEmpty else { return nil }

        var outputBuffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &outputBuffer) == kCVReturnSuccess,
              let destination = outputBuffer else {
            return nil
        }

        let bounds = CGRect(origin: .zero, size: canvasSize)
        var composed = CIImage(color: CIColor.black).cropped(to: bounds)

        for (i, slice) in slices.enumerated() {
            guard let buf = snapshot[i] else { continue }
            let src = CIImage(cvPixelBuffer: buf)
            let srcW = max(src.extent.width, 1)
            let srcH = max(src.extent.height, 1)
            let destRect = CGRect(
                x: slice.canvasNormalizedRect.origin.x * canvasSize.width,
                y: slice.canvasNormalizedRect.origin.y * canvasSize.height,
                width: slice.canvasNormalizedRect.width * canvasSize.width,
                height: slice.canvasNormalizedRect.height * canvasSize.height
            )
            let scaleX = destRect.width / srcW
            let scaleY = destRect.height / srcH
            let placed = src
                .transformed(by: CGAffineTransform(translationX: -src.extent.origin.x, y: -src.extent.origin.y))
                .transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
                .transformed(by: CGAffineTransform(translationX: destRect.origin.x, y: destRect.origin.y))
            composed = placed.composited(over: composed).cropped(to: bounds)
        }

        ciContext.render(composed, to: destination, bounds: bounds, colorSpace: CGColorSpaceCreateDeviceRGB())
        return destination
    }
}

/// Auxiliary ScreenCaptureKit output bridge for secondary displays in a multi-display Custom Region.
private final class MultiDisplayAuxiliaryBridge: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let sliceIndex: Int
    private let stitcher: MultiDisplayFrameStitcher
    private let onError: @Sendable (Error) -> Void

    init(sliceIndex: Int, stitcher: MultiDisplayFrameStitcher, onError: @escaping @Sendable (Error) -> Void) {
        self.sliceIndex = sliceIndex
        self.stitcher = stitcher
        self.onError = onError
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen,
              CMSampleBufferIsValid(sampleBuffer),
              CMSampleBufferDataIsReady(sampleBuffer),
              let pb = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            return
        }
        stitcher.updateSlice(sliceIndex, pixelBuffer: pb)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        onError(error)
    }
}

private final class StreamOutputBridge: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let writer: MP4RecordingWriter
    private let stateBox: LiveCompositorStateBox
    private let stitcher: MultiDisplayFrameStitcher?
    private let onError: @Sendable (Error) -> Void
    private let gateLock = NSLock()
    private var gateOpen: Bool
    private var latestWarmVideoBuffer: CMSampleBuffer?

    init(
        writer: MP4RecordingWriter,
        stateBox: LiveCompositorStateBox,
        initiallyOpen: Bool = true,
        stitcher: MultiDisplayFrameStitcher? = nil,
        onError: @escaping @Sendable (Error) -> Void
    ) {
        self.writer = writer
        self.stateBox = stateBox
        self.gateOpen = initiallyOpen
        self.stitcher = stitcher
        self.onError = onError
    }

    /// Discards any pre-countdown cached frame (e.g. from while the countdown was on screen).
    func discardWarmFrame() {
        gateLock.lock()
        latestWarmVideoBuffer = nil
        gateLock.unlock()
    }

    /// Opens the recording gate at the exact end of the countdown after SCStream + microphone
    /// hardware have already warmed up, immediately seeding the latest warm frame (guaranteed
    /// countdown-free because CountdownOverlayController uses `sharingType = .none` and is excluded
    /// from SCContentFilter) so t = 0.000s starts instantaneously with zero audio/video startup lag.
    func openRecordingGate() {
        gateLock.lock()
        gateOpen = true
        let warmBuffer = latestWarmVideoBuffer
        latestWarmVideoBuffer = nil
        gateLock.unlock()

        if let stitcher, let stitched = stitcher.stitchFrame() {
            let nowPTS = CMClockGetTime(CMClockGetHostTimeClock())
            writer.appendVideoPixelBuffer(stitched, at: nowPTS, state: stateBox.snapshot())
        } else if let warmBuffer {
            writer.seedWarmFrameIfNeeded(warmBuffer, state: stateBox.snapshot())
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        if type == .screen,
           let stitcher,
           CMSampleBufferIsValid(sampleBuffer),
           CMSampleBufferDataIsReady(sampleBuffer),
           let pb = CMSampleBufferGetImageBuffer(sampleBuffer) {
            stitcher.updateSlice(0, pixelBuffer: pb)
        }

        gateLock.lock()
        let isOpen = gateOpen
        if !isOpen {
            if type == .screen,
               CMSampleBufferIsValid(sampleBuffer),
               CMSampleBufferDataIsReady(sampleBuffer),
               CMSampleBufferGetImageBuffer(sampleBuffer) != nil {
                latestWarmVideoBuffer = sampleBuffer
            }
            gateLock.unlock()
            return
        }
        gateLock.unlock()

        switch type {
        case .screen:
            if let stitcher, let stitched = stitcher.stitchFrame() {
                let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
                writer.appendVideoPixelBuffer(stitched, at: pts, state: stateBox.snapshot())
            } else {
                writer.appendVideo(sampleBuffer, state: stateBox.snapshot())
            }
        case .audio:
            writer.appendSystemAudio(sampleBuffer)
        case .microphone:
            writer.appendMicrophoneAudio(sampleBuffer)
        @unknown default:
            break
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        onError(error)
    }
}

@MainActor
public final class ScreenCaptureEngine: ObservableObject {
    @Published public private(set) var displays: [CapturableDisplayInfo] = []
    @Published public private(set) var windows: [CapturableWindowInfo] = []
    @Published public var selectedDisplayID: CGDirectDisplayID?
    @Published public var selectedWindowID: CGWindowID?

    @Published public private(set) var isRecording: Bool = false
    @Published public private(set) var isPaused: Bool = false
    @Published public private(set) var countdownSecondsRemaining: Int?
    @Published public private(set) var elapsedSeconds: Int = 0
    @Published public private(set) var statusMessage: String = "Ready to record"
    @Published public private(set) var errorMessage: String?
    @Published public private(set) var lastRecordedURL: URL?
    @Published public private(set) var lastCaptionsSRTURL: URL?
    @Published public private(set) var isGeneratingCaptions: Bool = false
    @Published public private(set) var captionStatusMessage: String?
    @Published public private(set) var outputFolderURL: URL?
    @Published public private(set) var hasGlobalKeystrokeAccess: Bool = false
    @Published public private(set) var isRepositioningKeystrokeHUD: Bool = false
    @Published public private(set) var isPiPBubbleVisible: Bool = false
    public var isStudioCanvasOpen: Bool = false
    /// The app's live settings. Consent and caption keys are read from here when they are needed, never
    /// from the snapshot taken when the recording started.
    public weak var settingsStore: AppSettingsStore?
    public private(set) var isRecordingStudioCanvas: Bool = false
    private var isStartingRecording: Bool = false
    private var isFinalizing: Bool = false

    public let pipEngine = WebcamPiPEngine()
    private let pipWindowController = PiPBubbleWindowController()
    private let bookmarkStore = OutputFolderBookmarkStore()
    private let regionOverlay = RegionSelectionOverlayController()
    private let recordingRegionBorderOverlay = RecordingRegionBorderOverlayController()
    private let countdownOverlay = CountdownOverlayController()
    private let keystrokeMonitor = DualChannelKeystrokeMonitor()
    private let keystrokeOverlay = KeystrokeHUDOverlayController()
    private var keystrokeHUDState = KeystrokeHUDState()
    private var keystrokeFadeDuration: TimeInterval = 2.0
    private var keystrokeHUDEnabled: Bool = true
    private var previewHUDTimer: Timer?

    private var rawDisplays: [SCDisplay] = []
    private var rawWindows: [SCWindow] = []
    private var activeStream: SCStream?
    private var activeAdditionalStreams: [SCStream] = []
    private var activeAdditionalBridges: [MultiDisplayAuxiliaryBridge] = []
    private var activeBridge: StreamOutputBridge?
    private var activeWriter: MP4RecordingWriter?
    private var activeStateBox: LiveCompositorStateBox?
    private var activeRecordingSettings: AppSettings?
    private var selectedCustomRegionGlobalRect: CGRect?
    private var didShowTemporaryCustomRegionPiP: Bool = false
    private var activeScopedFolderURL: URL?
    private var activeFilterDisplay: SCDisplay?
    private var activeSessionID: UUID?
    private var startupInterruption: String?
    private var recordingStartedAt: Date?
    private var accumulatedActiveRecordingSeconds: TimeInterval = 0
    private var recordingActivity: (any NSObjectProtocol)?
    private var elapsedTimer: Timer?
    private var pointerPollTimer: Timer?
    private var countdownTask: Task<Void, Never>?

    private let videoQueue = DispatchQueue(label: "com.crispvanelabs.orbpane.sc.video", qos: .userInitiated)
    private let audioQueue = DispatchQueue(label: "com.crispvanelabs.orbpane.sc.audio", qos: .userInitiated)

    public init() {
        self.outputFolderURL = bookmarkStore.resolveFolderURL()
        self.hasGlobalKeystrokeAccess = keystrokeMonitor.hasGlobalAccess
    }

    public func refreshKeystrokeAccessStatus() {
        hasGlobalKeystrokeAccess = keystrokeMonitor.hasGlobalAccess
    }

    public func requestGlobalKeystrokeAccess() {
        _ = keystrokeMonitor.requestGlobalAccessIfNeeded()
        hasGlobalKeystrokeAccess = keystrokeMonitor.hasGlobalAccess
    }

    public func openInputMonitoringSettings() {
        keystrokeMonitor.openInputMonitoringSettings()
    }

    public func syncKeystrokeHUDEnabled(_ enabled: Bool, fadeSeconds: Double = 2.0) {
        keystrokeHUDEnabled = enabled
        keystrokeFadeDuration = fadeSeconds
        if !enabled {
            keystrokeHUDState = KeystrokeHUDState()
            keystrokeOverlay.hide()
            activeStateBox?.updateKeystrokeHUD(tokens: [], opacity: 0.0)
        }
    }

    /// Triggers Start Recording from the currently open Custom Region selector (if presented).
    @discardableResult
    public func startActiveCustomRegionIfPresented() -> Bool {
        regionOverlay.triggerStartFromMenuBar()
    }

    /// Optional external overlay window ID provider (e.g., macOS menu bar live timer pill)
    /// so it is excluded from ScreenCaptureKit output in addition to `sharingType = .none`.
    public var extraExcludedWindowIDsProvider: (() -> [CGWindowID])?

    public func syncKeystrokeHUDPosition(from settings: AppSettings) {
        keystrokeOverlay.setNormalizedPosition(
            x: settings.keystrokeHUDNormalizedX,
            y: settings.keystrokeHUDNormalizedY,
            displayID: settings.keystrokeHUDDisplayID,
            scale: settings.keystrokeHUDScale
        )
        activeStateBox?.updateKeystrokeHUDPosition(
            normalizedX: settings.keystrokeHUDNormalizedX,
            normalizedY: settings.keystrokeHUDNormalizedY,
            scale: settings.keystrokeHUDScale
        )
    }

    public func toggleRepositionKeystrokeHUD(settingsStore: AppSettingsStore) {
        if keystrokeOverlay.isRepositionSampleVisible {
            dismissRepositionKeystrokeHUD()
            return
        }
        isRepositioningKeystrokeHUD = true
        keystrokeOverlay.showRepositionSample(
            normalizedX: settingsStore.settings.keystrokeHUDNormalizedX,
            normalizedY: settingsStore.settings.keystrokeHUDNormalizedY,
            displayID: settingsStore.settings.keystrokeHUDDisplayID,
            scale: settingsStore.settings.keystrokeHUDScale,
            onPositionChanged: { [weak self, weak settingsStore] normX, normY, displayID in
                guard let self else { return }
                settingsStore?.settings.keystrokeHUDNormalizedX = normX
                settingsStore?.settings.keystrokeHUDNormalizedY = normY
                settingsStore?.settings.keystrokeHUDDisplayID = displayID
                self.activeStateBox?.updateKeystrokeHUDPosition(normalizedX: normX, normalizedY: normY)
            },
            onScaleChanged: { [weak self, weak settingsStore] newScale in
                guard let self else { return }
                settingsStore?.settings.keystrokeHUDScale = newScale
                if let current = settingsStore?.settings {
                    self.activeStateBox?.updateKeystrokeHUDPosition(
                        normalizedX: current.keystrokeHUDNormalizedX,
                        normalizedY: current.keystrokeHUDNormalizedY,
                        scale: newScale
                    )
                }
            },
            onClose: { [weak self] in
                self?.isRepositioningKeystrokeHUD = false
            }
        )
    }

    public func dismissRepositionKeystrokeHUD() {
        keystrokeOverlay.dismissRepositionSample(notifyClose: false)
        isRepositioningKeystrokeHUD = false
    }

    public func triggerTestKeystrokeBadge(tokens: [String] = ["⌘", "⇧", "4"], fadeSeconds: Double = 2.0) {
        keystrokeFadeDuration = fadeSeconds
        keystrokeHUDState.record(tokens: tokens, at: Date().timeIntervalSinceReferenceDate, duration: fadeSeconds)
        tickKeystrokeHUD()
        startPreviewHUDTimerIfNeeded()
    }

    public func syncPiPConfig(from settings: AppSettings) {
        pipEngine.syncConfig(from: settings)
        let norm = NormalizedPiPRect(
            x: settings.pipNormalizedX,
            y: settings.pipNormalizedY,
            width: settings.pipNormalizedWidth,
            height: settings.pipNormalizedHeight
        )
        activeStateBox?.updatePiP(
            enabled: settings.pipEnabled,
            normalizedRect: norm,
            isCustomPositioned: settings.pipIsCustomPositioned
        )
    }

    public func showPiPBubble(settingsStore: AppSettingsStore) async {
        guard !isStudioCanvasOpen else {
            hideFloatingPiPWindowOnly()
            return
        }
        pipEngine.syncConfig(from: settingsStore.settings)
        await pipEngine.start()
        pipWindowController.show(pipEngine: pipEngine, settingsStore: settingsStore) { [weak self] updatedNorm, updatedDisplayID in
            settingsStore.settings.pipIsCustomPositioned = true
            settingsStore.settings.pipNormalizedX = updatedNorm.x
            settingsStore.settings.pipNormalizedY = updatedNorm.y
            settingsStore.settings.pipNormalizedWidth = updatedNorm.width
            settingsStore.settings.pipNormalizedHeight = updatedNorm.height
            if let updatedDisplayID {
                settingsStore.settings.pipDisplayID = updatedDisplayID
            }
            self?.activeStateBox?.updatePiP(
                enabled: settingsStore.settings.pipEnabled,
                normalizedRect: updatedNorm,
                isCustomPositioned: true
            )
        }
        isPiPBubbleVisible = pipWindowController.isVisible
        await refreshDisplayFilterIfRecording()
    }

    /// Hides the floating external PiP window without stopping the camera engine
    /// (used when Studio Canvas is active so only Studio Canvas's own PiP bubble is shown).
    public func hideFloatingPiPWindowOnly() {
        pipWindowController.hide()
        isPiPBubbleVisible = false
    }

    public func hidePiPBubble() {
        pipWindowController.hide()
        pipEngine.stop()
        isPiPBubbleVisible = false
    }

    /// Synchronizes floating external PiP window visibility with `settingsStore.settings.pipEnabled`,
    /// capture mode (`App Window` / `Full Screen`), and Studio Canvas active state.
    public func syncPiPVisibility(settingsStore: AppSettingsStore) async {
        let settings = settingsStore.settings
        syncPiPConfig(from: settings)
        if !settings.pipEnabled {
            hidePiPBubble()
            return
        }
        if isStudioCanvasOpen {
            hideFloatingPiPWindowOnly()
            if !pipEngine.isRunning {
                await pipEngine.start()
            }
            return
        }
        if settings.captureMode == .appWindow || settings.captureMode == .fullScreen {
            await showPiPBubble(settingsStore: settingsStore)
        } else if !isRecording && !isStartingRecording && !regionOverlay.isPresented {
            hidePiPBubble() // No bubble is visible in this mode, so the camera must not stay on
        }
    }

    public func resetPiPBubblePosition(settingsStore: AppSettingsStore) {
        let defaultNorm = NormalizedPiPRect(x: 0.78, y: 0.72, width: 0.18, height: 0.24)
        settingsStore.settings.pipIsCustomPositioned = false
        settingsStore.settings.pipNormalizedX = defaultNorm.x
        settingsStore.settings.pipNormalizedY = defaultNorm.y
        settingsStore.settings.pipNormalizedWidth = defaultNorm.width
        settingsStore.settings.pipNormalizedHeight = defaultNorm.height
        settingsStore.settings.pipDisplayID = nil

        var targetScreen: NSScreen? = NSScreen.main ?? NSScreen.screens.first
        if settingsStore.settings.captureMode == .fullScreen, let dispID = selectedDisplayID {
            for screen in NSScreen.screens {
                if let screenID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
                   CGDirectDisplayID(screenID.uint32Value) == dispID {
                    targetScreen = screen
                    break
                }
            }
        }
        pipWindowController.resetFrame(to: defaultNorm, targetScreen: targetScreen)
        activeStateBox?.updatePiP(
            enabled: settingsStore.settings.pipEnabled,
            normalizedRect: defaultNorm,
            isCustomPositioned: false
        )
    }

    public var formattedElapsedTime: String {
        let mins = elapsedSeconds / 60
        let secs = elapsedSeconds % 60
        return String(format: "%02d:%02d", mins, secs)
    }

    /// Updates virtual pointer style live even while a recording is actively running.
    public func syncVirtualPointerStyle(from settings: AppSettings) {
        activeStateBox?.updateStyle(
            enabled: settings.virtualPointerEnabled,
            scale: settings.virtualPointerScale,
            colorHex: settings.virtualPointerColorHex,
            outlineColorHex: settings.virtualPointerOutlineColorHex,
            clickRingColorHex: settings.virtualPointerClickRingColorHex
        )
    }

    public func pauseRecording() {
        guard isRecording, !isPaused else { return }
        if let start = recordingStartedAt {
            accumulatedActiveRecordingSeconds += Date().timeIntervalSince(start)
        }
        recordingStartedAt = nil
        isPaused = true
        activeWriter?.setPaused(true)
        statusMessage = "Recording paused (\(formattedElapsedTime))"
    }

    public func resumeRecording() {
        guard isRecording, isPaused else { return }
        recordingStartedAt = Date()
        isPaused = false
        activeWriter?.setPaused(false)
        statusMessage = "Recording resumed (\(formattedElapsedTime))"
    }

    public func togglePauseResumeRecording() {
        if isPaused {
            resumeRecording()
        } else {
            pauseRecording()
        }
    }

    public func cancelCountdown() {
        countdownTask?.cancel()
        countdownTask = nil
        countdownSecondsRemaining = nil
        countdownOverlay.hide()
        if !isRecording {
            statusMessage = "Recording timer cancelled"
        }
    }

    public func refreshSources() async {
        errorMessage = nil
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            self.rawDisplays = content.displays
            self.displays = content.displays.enumerated().map { idx, disp in
                CapturableDisplayInfo(
                    id: disp.displayID,
                    label: "Display \(idx + 1) (\(disp.width) × \(disp.height))",
                    width: disp.width,
                    height: disp.height
                )
            }
            if selectedDisplayID == nil || !displays.contains(where: { $0.id == selectedDisplayID }) {
                selectedDisplayID = displays.first?.id
            }

            let ownBundleID = Bundle.main.bundleIdentifier ?? "com.crispvanelabs.orbpane"
            let filteredWindows = content.windows.filter { win in
                guard win.isOnScreen,
                      win.frame.width >= 100,
                      win.frame.height >= 80,
                      let app = win.owningApplication,
                      app.bundleIdentifier != ownBundleID else {
                    return false
                }
                return !(app.applicationName.isEmpty)
            }
            self.rawWindows = filteredWindows
            let rawDescriptors = filteredWindows.map { win in
                RawWindowDescriptor(
                    id: win.windowID,
                    appName: win.owningApplication?.applicationName ?? "App",
                    title: win.title ?? ""
                )
            }
            self.windows = WindowListFormatter.formatAndSort(rawDescriptors).map { entry in
                CapturableWindowInfo(
                    id: entry.id,
                    title: entry.title,
                    appName: entry.appName,
                    displayLabel: entry.displayLabel
                )
            }
            if selectedWindowID == nil || !windows.contains(where: { $0.id == selectedWindowID }) {
                selectedWindowID = windows.first?.id
            }
            statusMessage = "Found \(displays.count) display(s) and \(windows.count) window(s)"
        } catch {
            errorMessage = "Screen Recording permission required. Open System Settings → Privacy & Security → Screen & System Audio Recording, enable OrbPane, then click Refresh Sources."
            statusMessage = "Permission required"
        }
    }

    public func chooseOutputFolder() {
        let panel = NSOpenPanel()
        panel.title = "Choose Recording Output Folder"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try bookmarkStore.saveFolderURL(url)
                self.outputFolderURL = url
                self.errorMessage = nil
                self.statusMessage = "Output folder saved"
            } catch {
                self.errorMessage = "Could not save folder bookmark: \(error.localizedDescription)"
            }
        }
    }

    public func openRegionSelector(settingsStore: AppSettingsStore) {
        // Hide the standalone floating PiP window (without stopping the camera) so ONLY the single
        // interactive PiP bubble inside the Custom Region box is shown.
        hideFloatingPiPWindowOnly()
        regionOverlay.present(
            initialNormalized: settingsStore.settings.customRegion,
            pipEngine: pipEngine,
            settingsStore: settingsStore,
            onStartRecording: { [weak self] normalized, confirmedDisplayID, globalFrame in
                guard let self else { return }
                settingsStore.settings.customRegion = normalized
                settingsStore.settings.captureMode = .customRegion
                self.selectedCustomRegionGlobalRect = globalFrame
                if let confirmedDisplayID {
                    self.selectedDisplayID = confirmedDisplayID
                }
                self.statusMessage = "Custom region set — starting recording…"
                Task { @MainActor in
                    await self.startRecording(settings: settingsStore.settings)
                }
            },
            onCancel: { [weak self] in
                guard let self else { return }
                self.statusMessage = "Custom region unchanged"
                Task { @MainActor in await self.syncPiPVisibility(settingsStore: settingsStore) }
            }
        )
    }

    public func startRecording(settings: AppSettings) async {
        await startRecordingWithTimer(settings: settings, overrideWindowID: nil, suppressCompositorPiP: false)
    }

    /// Records the OrbPane Studio Canvas window directly (capturing the playing video,
    /// inserted image, or Text Mode note together with the live pinned PiP webcam bubble).
    public func startRecordingStudioCanvas(windowID: CGWindowID, settings: AppSettings) async {
        await startRecordingWithTimer(settings: settings, overrideWindowID: windowID, suppressCompositorPiP: true)
    }

    private func startRecordingWithTimer(
        settings: AppSettings,
        overrideWindowID: CGWindowID?,
        suppressCompositorPiP: Bool
    ) async {
        guard !isRecording, !isStartingRecording, countdownTask == nil else { return }
        guard !isFinalizing else {
            statusMessage = "Still saving the previous recording — try again in a moment"
            return
        }
        let delay = settings.effectiveRecordingCountdownSeconds
        let targetScreen: NSScreen? = {
            if let dispID = selectedDisplayID {
                for screen in NSScreen.screens {
                    if let screenID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
                       CGDirectDisplayID(screenID.uint32Value) == dispID {
                        return screen
                    }
                }
            }
            return NSScreen.main ?? NSScreen.screens.first
        }()

        // Pre-warm camera/sources during countdown to eliminate audio/hardware startup latency
        if settings.pipEnabled && !pipEngine.isRunning {
            pipEngine.syncConfig(from: settings)
            Task { await pipEngine.start() }
        }

        // Start SCStream + microphone hardware warm-up IMMEDIATELY while the visual countdown runs,
        // so CoreAudio/Bluetooth microphone cold-start finishes during the countdown instead of causing
        // a 3–4s audio delay after recording begins.
        if delay > 0 {
            countdownSecondsRemaining = delay
            let task = Task { @MainActor [weak self] in
                guard let self else { return }
                await self.startRecordingInternal(
                    settings: settings,
                    overrideWindowID: overrideWindowID,
                    suppressCompositorPiP: suppressCompositorPiP,
                    countdownDelay: delay,
                    countdownScreen: targetScreen
                )
            }
            self.countdownTask = task
            await task.value
            self.countdownTask = nil
            return
        }
        await startRecordingInternal(
            settings: settings,
            overrideWindowID: overrideWindowID,
            suppressCompositorPiP: suppressCompositorPiP,
            countdownDelay: 0,
            countdownScreen: targetScreen
        )
    }

    private func startRecordingInternal(
        settings: AppSettings,
        overrideWindowID: CGWindowID?,
        suppressCompositorPiP: Bool,
        countdownDelay: Int = 0,
        countdownScreen: NSScreen? = nil
    ) async {
        // Everything below suspends several times. The flag stops a second click or shortcut from
        // starting a second stream whose references would overwrite the first.
        guard !isRecording, !isStartingRecording, !isFinalizing else { return }
        isStartingRecording = true
        startupInterruption = nil
        defer { isStartingRecording = false }
        errorMessage = nil

        if rawDisplays.isEmpty {
            await refreshSources()
        }
        guard !rawDisplays.isEmpty else {
            return
        }

        let destinationFolder: URL
        if let saved = outputFolderURL ?? bookmarkStore.resolveFolderURL() {
            destinationFolder = saved
        } else {
            chooseOutputFolder()
            guard let chosen = outputFolderURL else {
                statusMessage = "Recording cancelled (no output folder selected)"
                return
            }
            destinationFolder = chosen
        }

        let didStartScope = destinationFolder.startAccessingSecurityScopedResource()
        if didStartScope {
            activeScopedFolderURL = destinationFolder
        }

        let exportConfig = YouTubeExportConfiguration(
            resolution: settings.youtubeResolution,
            codec: settings.youtubeCodec,
            frameRate: settings.youtubeFrameRate
        )
        let filename = YouTubeExportConfiguration.defaultFilename(resolution: settings.youtubeResolution)
        let outputURL = destinationFolder.appendingPathComponent(filename)

        dismissRepositionKeystrokeHUD()
        syncKeystrokeHUDPosition(from: settings)

        if countdownDelay > 0 {
            self.countdownSecondsRemaining = countdownDelay
            self.statusMessage = "Starting recording in \(countdownDelay)s…"
            self.countdownOverlay.show(secondsRemaining: countdownDelay, onScreen: countdownScreen)
        }

        let sessionID = UUID()
        activeSessionID = sessionID
        var pendingWriter: MP4RecordingWriter?

        do {
            let filter: SCContentFilter
            var filterDisplay: SCDisplay?
            var multiDisplaySlices: [MultiDisplayRegionSlice] = []
            let streamConfig = SCStreamConfiguration()
            streamConfig.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(exportConfig.frameRate))
            streamConfig.queueDepth = 6 // One more than before: the writer holds the last frame for still content
            streamConfig.scalesToFit = true
            streamConfig.ignoreShadowsSingleWindow = true
            // Hide OS cursor in captured stream when app-level virtual pointer is active (never touches OS cursor!)
            streamConfig.showsCursor = !settings.virtualPointerEnabled
            streamConfig.capturesAudio = settings.recordSystemAudio
            streamConfig.captureMicrophone = settings.recordMicrophone
            streamConfig.sampleRate = 48_000
            streamConfig.channelCount = 2

            let captureGlobalRect: CGRect

            if let targetWinID = overrideWindowID {
                let latestContent = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard let canvasWindow = latestContent.windows.first(where: { $0.windowID == targetWinID }) else {
                    throw RecordingWriterError.failedToStartWriting("Could not locate the Studio Canvas window. Make sure it is visible on screen.")
                }
                filter = SCContentFilter(desktopIndependentWindow: canvasWindow)
                captureGlobalRect = appKitFrame(forQuartzRect: canvasWindow.frame)
            } else {
                switch settings.captureMode {
                case .fullScreen:
                    guard let display = rawDisplays.first(where: { $0.displayID == selectedDisplayID }) ?? rawDisplays.first else {
                        throw RecordingWriterError.failedToStartWriting("No display selected.")
                    }
                    // Exclude OrbPane's own floating overlays so FrameCompositor renders exactly one clean
                    // PiP bubble and one keystroke badge, without window chrome.
                    keystrokeOverlay.pinForCapture()
                    filter = try await makeDisplayFilter(for: display)
                    filterDisplay = display
                    captureGlobalRect = appKitFrame(for: display)

                case .appWindow:
                    guard let window = rawWindows.first(where: { $0.windowID == selectedWindowID }) ?? rawWindows.first else {
                        throw RecordingWriterError.failedToStartWriting("No application window selected. Click Refresh Sources.")
                    }
                    filter = SCContentFilter(desktopIndependentWindow: window)
                    captureGlobalRect = appKitFrame(forQuartzRect: window.frame)

                case .customRegion:
                    let allDisplayFrames = rawDisplays.map { appKitFrame(for: $0) }
                    let candidateSlices: [MultiDisplayRegionSlice]
                    if let globalRect = selectedCustomRegionGlobalRect {
                        candidateSlices = MultiDisplayRegionMath.intersectingSlices(
                            globalRegion: globalRect,
                            displayFrames: allDisplayFrames
                        )
                    } else {
                        candidateSlices = []
                    }

                    if candidateSlices.count >= 2, let globalRect = selectedCustomRegionGlobalRect {
                        // Multi-display Custom Region spanning 2+ connected live displays!
                        multiDisplaySlices = candidateSlices
                        captureGlobalRect = globalRect
                        let primarySlice = candidateSlices[0]
                        let primaryDisplay = rawDisplays[primarySlice.displayIndex]
                        streamConfig.sourceRect = primarySlice.sourceLocalTopLeftRect

                        recordingRegionBorderOverlay.show(globalAppKitRect: captureGlobalRect) { [weak self] in
                            Task { @MainActor [weak self] in
                                await self?.stopRecording()
                            }
                        }
                        if settings.pipEnabled {
                            if !pipEngine.isRunning {
                                pipEngine.syncConfig(from: settings)
                                await pipEngine.start()
                            }
                            if !pipWindowController.isVisible {
                                let bubbleStore = settingsStore ?? AppSettingsStore()
                                pipWindowController.show(pipEngine: pipEngine, settingsStore: bubbleStore) { [weak self, weak settingsStore] updatedNorm, _ in
                                    settingsStore?.settings.pipIsCustomPositioned = true
                                    settingsStore?.settings.pipNormalizedX = updatedNorm.x
                                    settingsStore?.settings.pipNormalizedY = updatedNorm.y
                                    settingsStore?.settings.pipNormalizedWidth = updatedNorm.width
                                    settingsStore?.settings.pipNormalizedHeight = updatedNorm.height
                                    self?.activeStateBox?.updatePiP(
                                        enabled: settings.pipEnabled,
                                        normalizedRect: updatedNorm,
                                        isCustomPositioned: true
                                    )
                                }
                                didShowTemporaryCustomRegionPiP = true
                            }
                            let norm = NormalizedPiPRect(
                                x: settings.pipNormalizedX,
                                y: settings.pipNormalizedY,
                                width: settings.pipNormalizedWidth,
                                height: settings.pipNormalizedHeight
                            )
                            pipWindowController.positionInsideGlobalRect(
                                captureGlobalRect,
                                normalized: norm,
                                isCustomPositioned: settings.pipIsCustomPositioned
                            )
                        }
                        keystrokeOverlay.pinForCapture()
                        filter = try await makeDisplayFilter(for: primaryDisplay)
                        filterDisplay = primaryDisplay
                    } else {
                        guard let display = rawDisplays.first(where: { $0.displayID == selectedDisplayID }) ?? rawDisplays.first else {
                            throw RecordingWriterError.failedToStartWriting("No display selected for Custom Region.")
                        }
                        let displayFrame = appKitFrame(for: display)
                        let sourceRect = CaptureRegionMath.sourceRect(
                            from: settings.customRegion,
                            displaySize: displayFrame.size
                        )
                        streamConfig.sourceRect = sourceRect
                        // Convert display-local top-left sourceRect back to AppKit global bottom-left rect
                        let appKitY = displayFrame.origin.y + (displayFrame.height - sourceRect.origin.y - sourceRect.height)
                        captureGlobalRect = CGRect(
                            x: displayFrame.origin.x + sourceRect.origin.x,
                            y: appKitY,
                            width: sourceRect.width,
                            height: sourceRect.height
                        )
                        // Show dotted boundary box + outside top-right Stop Recording button during live recording
                        recordingRegionBorderOverlay.show(globalAppKitRect: captureGlobalRect) { [weak self] in
                            Task { @MainActor [weak self] in
                                await self?.stopRecording()
                            }
                        }
                        // Also show live PiP bubble inside the custom region if enabled (excluded from SCStream so .mp4 has 1 clean PiP)
                        if settings.pipEnabled {
                            if !pipEngine.isRunning {
                                pipEngine.syncConfig(from: settings)
                                await pipEngine.start()
                            }
                            if !pipWindowController.isVisible {
                                let bubbleStore = settingsStore ?? AppSettingsStore()
                                pipWindowController.show(pipEngine: pipEngine, settingsStore: bubbleStore) { [weak self, weak settingsStore] updatedNorm, _ in
                                    settingsStore?.settings.pipIsCustomPositioned = true
                                    settingsStore?.settings.pipNormalizedX = updatedNorm.x
                                    settingsStore?.settings.pipNormalizedY = updatedNorm.y
                                    settingsStore?.settings.pipNormalizedWidth = updatedNorm.width
                                    settingsStore?.settings.pipNormalizedHeight = updatedNorm.height
                                    self?.activeStateBox?.updatePiP(
                                        enabled: settings.pipEnabled,
                                        normalizedRect: updatedNorm,
                                        isCustomPositioned: true
                                    )
                                }
                                didShowTemporaryCustomRegionPiP = true
                            }
                            let norm = NormalizedPiPRect(
                                x: settings.pipNormalizedX,
                                y: settings.pipNormalizedY,
                                width: settings.pipNormalizedWidth,
                                height: settings.pipNormalizedHeight
                            )
                            pipWindowController.positionInsideGlobalRect(
                                captureGlobalRect,
                                normalized: norm,
                                isCustomPositioned: settings.pipIsCustomPositioned
                            )
                        }
                        keystrokeOverlay.pinForCapture()
                        filter = try await makeDisplayFilter(for: display)
                        filterDisplay = display
                    }
                }
            }

            // Request the source's own aspect ratio. Asking for 16:9 makes ScreenCaptureKit letterbox a
            // 16:10 display or a window inside the frame, which shifts the virtual pointer off its target.
            let streamSize = CaptureRegionMath.streamPixelSize(
                sourceSize: captureGlobalRect.size,
                into: CGSize(width: exportConfig.resolution.width, height: exportConfig.resolution.height)
            )
            let multiStitcher: MultiDisplayFrameStitcher?
            if multiDisplaySlices.count >= 2 {
                let primarySlice = multiDisplaySlices[0]
                let sliceW = max(64, Int((Double(streamSize.width) * primarySlice.canvasNormalizedRect.width).rounded()) & ~1)
                let sliceH = max(64, Int((Double(streamSize.height) * primarySlice.canvasNormalizedRect.height).rounded()) & ~1)
                streamConfig.width = sliceW
                streamConfig.height = sliceH
                multiStitcher = MultiDisplayFrameStitcher(
                    canvasSize: CGSize(width: streamSize.width, height: streamSize.height),
                    slices: multiDisplaySlices
                )
            } else {
                streamConfig.width = streamSize.width
                streamConfig.height = streamSize.height
                multiStitcher = nil
            }

            if settings.pipEnabled && !pipEngine.isRunning {
                pipEngine.syncConfig(from: settings)
                await pipEngine.start()
            }

            let initialPiPNorm = NormalizedPiPRect(
                x: settings.pipNormalizedX,
                y: settings.pipNormalizedY,
                width: settings.pipNormalizedWidth,
                height: settings.pipNormalizedHeight
            )
            let engineRef = pipEngine
            let stateBox = LiveCompositorStateBox(
                virtualPointerEnabled: settings.virtualPointerEnabled,
                virtualPointerScale: settings.virtualPointerScale,
                virtualPointerColorHex: settings.virtualPointerColorHex,
                virtualPointerOutlineColorHex: settings.virtualPointerOutlineColorHex,
                virtualPointerClickRingColorHex: settings.virtualPointerClickRingColorHex,
                captureGlobalRect: captureGlobalRect,
                keystrokeHUDNormalizedX: settings.keystrokeHUDNormalizedX,
                keystrokeHUDNormalizedY: settings.keystrokeHUDNormalizedY,
                keystrokeHUDScale: settings.keystrokeHUDScale,
                pipEnabled: settings.pipEnabled,
                pipNormalizedRect: initialPiPNorm,
                pipIsCustomPositioned: settings.pipIsCustomPositioned,
                pipSuppressed: suppressCompositorPiP,
                pipImageProvider: { engineRef.latestCompositorCIImage() }
            )
            stateBox.updatePointer(
                location: NSEvent.mouseLocation,
                isPressed: (NSEvent.pressedMouseButtons & 1) != 0
            )

            let onInterruption: @Sendable (String) -> Void = { [weak self] message in
                Task { @MainActor [weak self] in
                    await self?.handleInterruption(message, sessionID: sessionID)
                }
            }

            let writer = try MP4RecordingWriter(
                outputURL: outputURL,
                configuration: exportConfig,
                includeSystemAudio: settings.recordSystemAudio,
                includeMicrophone: settings.recordMicrophone,
                overlayStateProvider: { stateBox.snapshot() },
                onFailure: onInterruption
            )
            pendingWriter = writer

            let bridge = StreamOutputBridge(
                writer: writer,
                stateBox: stateBox,
                initiallyOpen: countdownDelay <= 0,
                stitcher: multiStitcher
            ) { streamError in
                onInterruption(streamError.localizedDescription)
            }

            let stream = SCStream(filter: filter, configuration: streamConfig, delegate: bridge)
            try stream.addStreamOutput(bridge, type: .screen, sampleHandlerQueue: videoQueue)
            if settings.recordSystemAudio {
                try stream.addStreamOutput(bridge, type: .audio, sampleHandlerQueue: audioQueue)
            }
            if settings.recordMicrophone {
                try stream.addStreamOutput(bridge, type: .microphone, sampleHandlerQueue: audioQueue)
            }

            // Start auxiliary display streams when Custom Region spans 2+ connected live displays
            var auxStreams: [SCStream] = []
            var auxBridges: [MultiDisplayAuxiliaryBridge] = []
            if let stitcher = multiStitcher, multiDisplaySlices.count >= 2 {
                for sliceIdx in 1..<multiDisplaySlices.count {
                    let slice = multiDisplaySlices[sliceIdx]
                    let auxDisplay = rawDisplays[slice.displayIndex]
                    let auxFilter = try await makeDisplayFilter(for: auxDisplay)
                    let auxConfig = SCStreamConfiguration()
                    auxConfig.minimumFrameInterval = streamConfig.minimumFrameInterval
                    auxConfig.queueDepth = 4
                    auxConfig.scalesToFit = true
                    auxConfig.showsCursor = !settings.virtualPointerEnabled
                    auxConfig.capturesAudio = false
                    auxConfig.captureMicrophone = false
                    auxConfig.sourceRect = slice.sourceLocalTopLeftRect
                    auxConfig.width = max(64, Int((Double(streamSize.width) * slice.canvasNormalizedRect.width).rounded()) & ~1)
                    auxConfig.height = max(64, Int((Double(streamSize.height) * slice.canvasNormalizedRect.height).rounded()) & ~1)

                    let auxBridge = MultiDisplayAuxiliaryBridge(sliceIndex: sliceIdx, stitcher: stitcher) { err in
                        onInterruption(err.localizedDescription)
                    }
                    let auxStream = SCStream(filter: auxFilter, configuration: auxConfig, delegate: auxBridge)
                    try auxStream.addStreamOutput(auxBridge, type: .screen, sampleHandlerQueue: videoQueue)
                    try await auxStream.startCapture()
                    auxStreams.append(auxStream)
                    auxBridges.append(auxBridge)
                }
            }

            // Start SCStream + microphone capture immediately so hardware warms up during the countdown!
            try await stream.startCapture()

            dismissRepositionKeystrokeHUD()
        syncKeystrokeHUDPosition(from: settings)

        if countdownDelay > 0 {
                for remaining in stride(from: countdownDelay, through: 1, by: -1) {
                    if Task.isCancelled || startupInterruption != nil {
                        self.countdownOverlay.hide()
                        self.countdownSecondsRemaining = nil
                        try? await stream.stopCapture()
                        for aux in auxStreams { try? await aux.stopCapture() }
                        writer.cancel()
                        activeSessionID = nil
                        recordingRegionBorderOverlay.hide()
                        keystrokeOverlay.unpinAfterCapture()
                        hideTemporaryCustomRegionPiP()
                        releaseScopedFolder()
                        regionOverlay.restoreHiddenWindows()
                        if let msg = startupInterruption {
                            self.errorMessage = msg
                            self.statusMessage = "Recording interrupted during countdown"
                        } else {
                            self.statusMessage = "Recording timer cancelled"
                        }
                        return
                    }
                    self.countdownSecondsRemaining = remaining
                    self.statusMessage = "Starting recording in \(remaining)s…"
                    self.countdownOverlay.show(secondsRemaining: remaining, onScreen: countdownScreen)
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                }
                self.countdownOverlay.hide()
                self.countdownSecondsRemaining = nil
                // Flush WindowServer compositor and discard any frame captured before hide()
                bridge.discardWarmFrame()
                try? await Task.sleep(nanoseconds: 80_000_000)
                if Task.isCancelled || startupInterruption != nil {
                    try? await stream.stopCapture()
                    for aux in auxStreams { try? await aux.stopCapture() }
                    writer.cancel()
                    activeSessionID = nil
                    recordingRegionBorderOverlay.hide()
                    keystrokeOverlay.unpinAfterCapture()
                    hideTemporaryCustomRegionPiP()
                    releaseScopedFolder()
                    regionOverlay.restoreHiddenWindows()
                    return
                }
                // Countdown just hit 0 — microphone & video are already 100% warmed up; open the gate now!
                bridge.openRecordingGate()
            }

            self.activeWriter = writer
            self.activeStateBox = stateBox
            self.activeRecordingSettings = settings
            self.activeBridge = bridge
            self.activeStream = stream
            self.activeAdditionalStreams = auxStreams
            self.activeAdditionalBridges = auxBridges
            self.activeFilterDisplay = filterDisplay
            self.isRecordingStudioCanvas = overrideWindowID != nil
            self.keystrokeHUDEnabled = settings.keystrokeHUDEnabled
            self.keystrokeFadeDuration = settings.keystrokeHUDFadeSeconds
            self.isRecording = true
            self.isPaused = false
            self.elapsedSeconds = 0
            self.statusMessage = "Recording \(settings.captureMode.displayTitle) at \(settings.youtubeResolution.displayTitle)…"
            if settings.keystrokeHUDEnabled {
                startKeystrokeMonitoring()
            }
            startTimers()
            // Keep the display awake and timers accurate: during a recording OrbPane is usually in the background.
            recordingActivity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated, .idleDisplaySleepDisabled, .latencyCritical],
                reason: "Recording the screen"
            )
            if let message = startupInterruption {
                Task { @MainActor [weak self] in
                    await self?.stopRecording(interruption: message)
                }
            }
        } catch {
            countdownOverlay.hide()
            countdownSecondsRemaining = nil
            activeSessionID = nil
            pendingWriter?.cancel()
            recordingRegionBorderOverlay.hide()
            keystrokeOverlay.unpinAfterCapture()
            hideTemporaryCustomRegionPiP()
            releaseScopedFolder()
            regionOverlay.restoreHiddenWindows()
            errorMessage = error.localizedDescription
            statusMessage = "Could not start recording"
        }
    }

    /// Stops and saves the recording. `interruption` explains a stop that the user did not ask for.
    public func stopRecording(interruption: String? = nil, runCaptions: Bool = true) async {
        guard isRecording, let stream = activeStream else { return }

        // Take ownership of this session before the first suspension point, so that nothing below can
        // touch the state of a recording that starts later.
        let writer = activeWriter
        let bridge = activeBridge
        let auxStreams = activeAdditionalStreams
        let auxBridges = activeAdditionalBridges
        let capturedSettings = activeRecordingSettings
        let scopedFolder = activeScopedFolderURL
        activeStream = nil
        activeAdditionalStreams = []
        activeAdditionalBridges = []
        activeWriter = nil
        activeBridge = nil
        activeStateBox = nil
        activeRecordingSettings = nil
        activeScopedFolderURL = nil
        activeFilterDisplay = nil
        activeSessionID = nil
        isRecordingStudioCanvas = false
        isRecording = false
        isPaused = false
        isFinalizing = true

        stopTimers()
        if let activity = recordingActivity {
            ProcessInfo.processInfo.endActivity(activity)
            recordingActivity = nil
        }
        recordingRegionBorderOverlay.hide()
        hideTemporaryCustomRegionPiP()
        pipWindowController.endContainedPlacement()
        keystrokeMonitor.stop()
        keystrokeOverlay.unpinAfterCapture()
        keystrokeHUDState = KeystrokeHUDState()
        statusMessage = "Finalizing YouTube MP4…"

        try? await stream.stopCapture()
        for aux in auxStreams { try? await aux.stopCapture() }
        withExtendedLifetime(bridge) {}
        withExtendedLifetime(auxBridges) {}

        var savedURL: URL?
        if let writer {
            do {
                let url = try await writer.finish()
                savedURL = url
                lastRecordedURL = url
                lastCaptionsSRTURL = nil
                statusMessage = "Saved: \(url.lastPathComponent)"
                errorMessage = interruption.map { "Recording stopped early: \($0) Everything up to that point was saved." }
            } catch {
                errorMessage = interruption ?? error.localizedDescription
                statusMessage = "Recording did not save"
            }
        }
        isFinalizing = false
        regionOverlay.restoreHiddenWindows()

        if runCaptions, let savedURL,
           let current = settingsStore?.settings ?? capturedSettings, current.captionsEnabled {
            await generateCaptions(for: savedURL, settings: current)
        }
        scopedFolder?.stopAccessingSecurityScopedResource()
    }

    private func handleInterruption(_ message: String, sessionID: UUID) async {
        guard activeSessionID == sessionID else { return } // Late callback from an earlier recording
        if isStartingRecording {
            startupInterruption = message
        } else {
            await stopRecording(interruption: message)
        }
    }

    private func hideTemporaryCustomRegionPiP() {
        guard didShowTemporaryCustomRegionPiP else { return }
        didShowTemporaryCustomRegionPiP = false
        if isStudioCanvasOpen {
            hideFloatingPiPWindowOnly()
        } else {
            hidePiPBubble()
        }
    }

    /// True while quitting now would leave an unplayable file: the MP4 index is written only at the end.
    public var needsFinalizationBeforeQuit: Bool {
        isRecording || isStartingRecording || isFinalizing
    }

    public func finalizeForTermination() async {
        // A start can be stuck behind a permission prompt, so do not wait for it forever.
        for _ in 0..<200 where isStartingRecording {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        await stopRecording(runCaptions: false)
        while isFinalizing {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    private func makeDisplayFilter(for display: SCDisplay) async throws -> SCContentFilter {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        var ownOverlayIDs = Set([
            pipWindowController.windowID,
            recordingRegionBorderOverlay.windowID,
            recordingRegionBorderOverlay.stopButtonWindowID,
            keystrokeOverlay.windowID,
            keystrokeOverlay.repositionWindowID,
            countdownOverlay.windowID
        ].compactMap { $0 })
        if let extra = extraExcludedWindowIDsProvider?() {
            ownOverlayIDs.formUnion(extra)
        }
        // Exclude ALL OrbPane overlay/floating/statusBar panels (including the floating
        // timer/Start/Stop recorder widget regardless of window level) by excluding OrbPane
        // as an application and only excepting standard layer-0 OrbPane app windows.
        let ownPID = ProcessInfo.processInfo.processIdentifier
        if let ownApp = content.applications.first(where: { $0.processID == ownPID }) {
            let allowedOwnWindows = content.windows.filter { win in
                win.owningApplication?.processID == ownPID
                    && win.windowLayer == 0
                    && !ownOverlayIDs.contains(win.windowID)
            }
            return SCContentFilter(
                display: display,
                excludingApplications: [ownApp],
                exceptingWindows: allowedOwnWindows
            )
        }
        return SCContentFilter(
            display: display,
            excludingWindows: content.windows.filter { ownOverlayIDs.contains($0.windowID) }
        )
    }

    /// A bubble first shown during a recording has a window that the running filter does not exclude yet.
    private func refreshDisplayFilterIfRecording() async {
        guard isRecording, let display = activeFilterDisplay,
              let filter = try? await makeDisplayFilter(for: display) else { return }
        activeStream?.updateContentFilter(filter, completionHandler: nil)
    }

    public func generateCaptionsForLastRecording(settings: AppSettings) async {
        guard let url = lastRecordedURL else { return }
        let folder = outputFolderURL ?? bookmarkStore.resolveFolderURL()
        let didStart = folder?.startAccessingSecurityScopedResource() ?? false
        defer {
            if didStart { folder?.stopAccessingSecurityScopedResource() }
        }
        await generateCaptions(for: url, settings: settings)
    }

    public func revealLastCaptionsInFinder() {
        guard let url = lastCaptionsSRTURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    private func generateCaptions(for videoURL: URL, settings: AppSettings) async {
        guard !isGeneratingCaptions else {
            captionStatusMessage = "Still captioning the previous recording. Click Generate Captions when it has finished."
            return
        }
        isGeneratingCaptions = true
        captionStatusMessage = "Extracting audio & running top-to-bottom BYOK AI captions…"
        defer { isGeneratingCaptions = false }

        do {
            let extracted = try await CaptionAudioExtractor.extractM4A(from: videoURL)
            defer { try? FileManager.default.removeItem(at: extracted.audioURL) }

            // Consent may have been revoked during the recording or the extraction. Use the live value.
            let current = settingsStore?.settings ?? settings
            let liveStore = settingsStore
            let result = try await CaptionFailoverExecutor.runTopToBottom(
                audioFileURL: extracted.audioURL,
                durationSeconds: extracted.durationSeconds,
                slots: current.captionKeySlots,
                consentGranted: current.captionsConsentGranted,
                keyLookup: { KeychainKeyStore.shared.readKey(for: $0) },
                client: URLSessionCaptionClient(),
                isConsentCurrent: { @MainActor in
                    liveStore?.settings.captionsConsentGranted ?? current.captionsConsentGranted
                }
            )

            let baseURL = videoURL.deletingPathExtension()
            let srtURL = baseURL.appendingPathExtension("srt")
            let vttURL = baseURL.appendingPathExtension("vtt")
            try SRTFormatter.formatSRT(result.segments).write(to: srtURL, atomically: true, encoding: .utf8)
            try SRTFormatter.formatVTT(result.segments).write(to: vttURL, atomically: true, encoding: .utf8)

            self.lastCaptionsSRTURL = srtURL
            self.captionStatusMessage = "Captions saved (\(srtURL.lastPathComponent)) via Priority #\(result.usedPriorityIndex + 1) (\(result.usedProvider.displayTitle))"
        } catch {
            self.captionStatusMessage = "Captions error: \(error.localizedDescription)"
        }
    }

    public func revealLastRecordingInFinder() {
        guard let url = lastRecordedURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    public func saveLastRecordingAs() {
        guard let sourceURL = lastRecordedURL else { return }
        let panel = NSSavePanel()
        panel.title = "Save Recording Copy As…"
        panel.nameFieldStringValue = sourceURL.lastPathComponent
        panel.allowedContentTypes = [.mpeg4Movie]
        if panel.runModal() == .OK, let destination = panel.url {
            let folder = outputFolderURL ?? bookmarkStore.resolveFolderURL()
            statusMessage = "Exporting copy…"
            Task { @MainActor [weak self] in
                do {
                    let didCopy = try await Task.detached(priority: .userInitiated) {
                        try Self.exportCopy(of: sourceURL, to: destination, sourceFolder: folder)
                    }.value
                    self?.statusMessage = didCopy
                        ? "Exported copy: \(destination.lastPathComponent)"
                        : "Already saved at that location: \(destination.lastPathComponent)"
                } catch {
                    self?.errorMessage = "Save As failed: \(error.localizedDescription)"
                }
            }
        }
    }

    /// Copies off the main thread. Returns false, touching nothing, when `destination` is the recording
    /// itself: removing "the existing file" first would delete the only copy.
    private nonisolated static func exportCopy(of source: URL, to destination: URL, sourceFolder: URL?) throws -> Bool {
        // In the sandbox, a bookmarked folder is readable only between start and stop.
        let didStart = sourceFolder?.startAccessingSecurityScopedResource() ?? false
        defer { if didStart { sourceFolder?.stopAccessingSecurityScopedResource() } }

        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: destination.path) else {
            try fileManager.copyItem(at: source, to: destination)
            return true
        }
        let sourceID = try? source.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
        let destinationID = try? destination.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
        if let sourceID, let destinationID, sourceID.isEqual(destinationID) {
            return false
        }
        // Copy completely first, then swap, so a failed copy cannot destroy the file being replaced.
        let staging = try fileManager.url(
            for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: destination, create: true
        )
        defer { try? fileManager.removeItem(at: staging) }
        let staged = staging.appendingPathComponent(destination.lastPathComponent)
        try fileManager.copyItem(at: source, to: staged)
        _ = try fileManager.replaceItemAt(destination, withItemAt: staged)
        return true
    }

    private func appKitFrame(for display: SCDisplay) -> CGRect {
        for screen in NSScreen.screens {
            if let screenID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
               CGDirectDisplayID(screenID.uint32Value) == display.displayID {
                return screen.frame
            }
        }
        return NSScreen.main?.frame ?? CGRect(x: 0, y: 0, width: display.width, height: display.height)
    }

    private func appKitFrame(forQuartzRect quartzRect: CGRect) -> CGRect {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 1080
        let appKitY = primaryHeight - quartzRect.origin.y - quartzRect.height
        return CGRect(x: quartzRect.origin.x, y: appKitY, width: quartzRect.width, height: quartzRect.height)
    }

    private func startTimers() {
        stopTimers()
        accumulatedActiveRecordingSeconds = 0
        recordingStartedAt = Date()
        // `.common` modes: default-mode timers stop while a menu is open or a control is being dragged,
        // which freezes the recorded pointer and makes a counted clock fall behind.
        let elapsed = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isRecording, !self.isPaused, let start = self.recordingStartedAt else { return }
                let totalSeconds = self.accumulatedActiveRecordingSeconds + Date().timeIntervalSince(start)
                let seconds = max(0, Int(totalSeconds))
                if self.elapsedSeconds != seconds { self.elapsedSeconds = seconds }

                let liveSettings = self.settingsStore?.settings ?? self.activeRecordingSettings
                if let maxSecs = liveSettings?.maxRecordingDurationSeconds, seconds >= maxSecs {
                    let mins = liveSettings?.maxRecordingDurationMinutes ?? (maxSecs / 60)
                    await self.stopRecording(interruption: "Reached maximum recording duration (\(mins) min).")
                    return
                }
                if let maxBytes = liveSettings?.maxRecordingFileSizeBytes,
                   let writer = self.activeWriter,
                   writer.currentStagedFileSizeBytes() >= maxBytes {
                    let val = liveSettings?.maxRecordingFileSizeValue ?? 0
                    let unit = liveSettings?.maxRecordingFileSizeUnit.displayTitle ?? "MB"
                    await self.stopRecording(interruption: "Reached maximum recording file size (\(val) \(unit)).")
                    return
                }
            }
        }
        RunLoop.main.add(elapsed, forMode: .common)
        elapsedTimer = elapsed

        let pointer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.activeStateBox?.updatePointer(
                    location: NSEvent.mouseLocation,
                    isPressed: (NSEvent.pressedMouseButtons & 1) != 0
                )
                self.tickKeystrokeHUD()
            }
        }
        RunLoop.main.add(pointer, forMode: .common)
        pointerPollTimer = pointer
    }

    private func startKeystrokeMonitoring() {
        hasGlobalKeystrokeAccess = keystrokeMonitor.hasGlobalAccess
        keystrokeMonitor.start { [weak self] tokens in
            guard let self, self.keystrokeHUDEnabled else { return }
            self.keystrokeHUDState.record(
                tokens: tokens,
                at: Date().timeIntervalSinceReferenceDate,
                duration: self.keystrokeFadeDuration
            )
            self.tickKeystrokeHUD()
        }
    }

    private func tickKeystrokeHUD() {
        let now = Date().timeIntervalSinceReferenceDate
        keystrokeHUDState.pruneIfExpired(at: now)
        if let snap = keystrokeHUDState.renderSnapshot(at: now) {
            activeStateBox?.updateKeystrokeHUD(tokens: snap.tokens, opacity: snap.opacity)
            keystrokeOverlay.update(tokens: snap.tokens, opacity: snap.opacity)
        } else {
            activeStateBox?.updateKeystrokeHUD(tokens: [], opacity: 0.0)
            keystrokeOverlay.hide()
            if !isRecording {
                previewHUDTimer?.invalidate()
                previewHUDTimer = nil
            }
        }
    }

    private func startPreviewHUDTimerIfNeeded() {
        guard !isRecording, previewHUDTimer == nil else { return }
        previewHUDTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tickKeystrokeHUD()
            }
        }
    }

    private func stopTimers() {
        elapsedTimer?.invalidate()
        elapsedTimer = nil
        pointerPollTimer?.invalidate()
        pointerPollTimer = nil
        recordingStartedAt = nil
    }

    private func releaseScopedFolder() {
        if let scoped = activeScopedFolderURL {
            scoped.stopAccessingSecurityScopedResource()
            activeScopedFolderURL = nil
        }
    }
}
