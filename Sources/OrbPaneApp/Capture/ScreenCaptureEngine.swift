import Foundation
import AppKit
import ScreenCaptureKit
import CoreMedia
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
    private var pipEnabled: Bool
    private var pipNormalizedRect: NormalizedPiPRect
    private var pipIsCustomPositioned: Bool
    private let pipImageProvider: @Sendable () -> CIImage?

    init(
        virtualPointerEnabled: Bool,
        virtualPointerScale: Double,
        virtualPointerColorHex: String,
        virtualPointerOutlineColorHex: String,
        virtualPointerClickRingColorHex: String,
        captureGlobalRect: CGRect,
        pipEnabled: Bool,
        pipNormalizedRect: NormalizedPiPRect,
        pipIsCustomPositioned: Bool,
        pipImageProvider: @escaping @Sendable () -> CIImage?
    ) {
        self.virtualPointerEnabled = virtualPointerEnabled
        self.virtualPointerScale = virtualPointerScale
        self.virtualPointerColorHex = virtualPointerColorHex
        self.virtualPointerOutlineColorHex = virtualPointerOutlineColorHex
        self.virtualPointerClickRingColorHex = virtualPointerClickRingColorHex
        self.captureGlobalRect = captureGlobalRect
        self.pipEnabled = pipEnabled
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

    func updatePiP(enabled: Bool, normalizedRect: NormalizedPiPRect, isCustomPositioned: Bool) {
        lock.lock()
        pipEnabled = enabled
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
            pipEnabled: isPiPEnabled,
            pipNormalizedRect: pipRect,
            pipIsCustomPositioned: isCustomPiP,
            pipImageBox: pipBox
        )
    }
}

private final class StreamOutputBridge: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let writer: MP4RecordingWriter
    private let stateBox: LiveCompositorStateBox
    private let onError: @Sendable (Error) -> Void

    init(
        writer: MP4RecordingWriter,
        stateBox: LiveCompositorStateBox,
        onError: @escaping @Sendable (Error) -> Void
    ) {
        self.writer = writer
        self.stateBox = stateBox
        self.onError = onError
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        switch type {
        case .screen:
            writer.appendVideo(sampleBuffer, state: stateBox.snapshot())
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
    @Published public private(set) var isPiPBubbleVisible: Bool = false
    public var isStudioCanvasOpen: Bool = false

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
    private var activeBridge: StreamOutputBridge?
    private var activeWriter: MP4RecordingWriter?
    private var activeStateBox: LiveCompositorStateBox?
    private var activeRecordingSettings: AppSettings?
    private var didShowTemporaryCustomRegionPiP: Bool = false
    private var activeScopedFolderURL: URL?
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
        pipWindowController.show(pipEngine: pipEngine, settingsStore: settingsStore) { [weak self] updatedNorm in
            settingsStore.settings.pipIsCustomPositioned = true
            settingsStore.settings.pipNormalizedX = updatedNorm.x
            settingsStore.settings.pipNormalizedY = updatedNorm.y
            settingsStore.settings.pipNormalizedWidth = updatedNorm.width
            settingsStore.settings.pipNormalizedHeight = updatedNorm.height
            self?.activeStateBox?.updatePiP(
                enabled: settingsStore.settings.pipEnabled,
                normalizedRect: updatedNorm,
                isCustomPositioned: true
            )
        }
        isPiPBubbleVisible = pipWindowController.isVisible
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
        } else {
            hideFloatingPiPWindowOnly()
        }
    }

    public func resetPiPBubblePosition(settingsStore: AppSettingsStore) {
        let defaultNorm = NormalizedPiPRect(x: 0.78, y: 0.72, width: 0.18, height: 0.24)
        settingsStore.settings.pipIsCustomPositioned = false
        settingsStore.settings.pipNormalizedX = defaultNorm.x
        settingsStore.settings.pipNormalizedY = defaultNorm.y
        settingsStore.settings.pipNormalizedWidth = defaultNorm.width
        settingsStore.settings.pipNormalizedHeight = defaultNorm.height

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
        regionOverlay.present(
            initialNormalized: settingsStore.settings.customRegion,
            pipEngine: pipEngine,
            settingsStore: settingsStore,
            onStartRecording: { [weak self] normalized, confirmedDisplayID in
                guard let self else { return }
                settingsStore.settings.customRegion = normalized
                settingsStore.settings.captureMode = .customRegion
                if let confirmedDisplayID {
                    self.selectedDisplayID = confirmedDisplayID
                }
                self.statusMessage = "Custom region set — starting recording…"
                Task { @MainActor in
                    await self.startRecording(settings: settingsStore.settings)
                }
            },
            onCancel: { [weak self] in
                self?.statusMessage = "Custom region unchanged"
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
        guard !isRecording, countdownSecondsRemaining == nil else { return }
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

        if delay > 0 {
            let task = Task { @MainActor [weak self] in
                guard let self else { return }
                for remaining in stride(from: delay, through: 1, by: -1) {
                    if Task.isCancelled {
                        self.countdownOverlay.hide()
                        return
                    }
                    self.countdownSecondsRemaining = remaining
                    self.statusMessage = "Starting recording in \(remaining)s…"
                    self.countdownOverlay.show(secondsRemaining: remaining, onScreen: targetScreen)
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                }
                self.countdownOverlay.hide()
                if Task.isCancelled { return }
                self.countdownSecondsRemaining = nil
                self.countdownTask = nil
                await self.startRecordingInternal(
                    settings: settings,
                    overrideWindowID: overrideWindowID,
                    suppressCompositorPiP: suppressCompositorPiP
                )
            }
            self.countdownTask = task
            await task.value
            return
        }
        await startRecordingInternal(
            settings: settings,
            overrideWindowID: overrideWindowID,
            suppressCompositorPiP: suppressCompositorPiP
        )
    }

    private func startRecordingInternal(
        settings: AppSettings,
        overrideWindowID: CGWindowID?,
        suppressCompositorPiP: Bool
    ) async {
        guard !isRecording else { return }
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

        do {
            let filter: SCContentFilter
            let streamConfig = SCStreamConfiguration()
            streamConfig.width = exportConfig.resolution.width
            streamConfig.height = exportConfig.resolution.height
            streamConfig.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(exportConfig.frameRate))
            streamConfig.queueDepth = 5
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
                    // Fetch ALL live windows (including OrbPane's own floating PiP window!) so SCStream excludes
                    // our floating PiP overlay and FrameCompositor renders exactly ONE clean PiP bubble without chrome.
                    let latestContent = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                    let fullScreenExcluded = latestContent.windows.filter { win in
                        if let pipID = pipWindowController.windowID, win.windowID == pipID { return true }
                        if let borderID = recordingRegionBorderOverlay.windowID, win.windowID == borderID { return true }
                        return false
                    }
                    filter = SCContentFilter(display: display, excludingWindows: fullScreenExcluded)
                    captureGlobalRect = appKitFrame(for: display)

                case .appWindow:
                    guard let window = rawWindows.first(where: { $0.windowID == selectedWindowID }) ?? rawWindows.first else {
                        throw RecordingWriterError.failedToStartWriting("No application window selected. Click Refresh Sources.")
                    }
                    filter = SCContentFilter(desktopIndependentWindow: window)
                    captureGlobalRect = appKitFrame(forQuartzRect: window.frame)

                case .customRegion:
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
                    // Show dotted boundary box around the custom region on the target display during live recording
                    recordingRegionBorderOverlay.show(globalAppKitRect: captureGlobalRect)
                    // Also show live PiP bubble inside the custom region if enabled (excluded from SCStream so .mp4 has 1 clean PiP)
                    if settings.pipEnabled {
                        if !pipEngine.isRunning {
                            pipEngine.syncConfig(from: settings)
                            await pipEngine.start()
                        }
                        if !pipWindowController.isVisible {
                            let tempStore = AppSettingsStore()
                            tempStore.settings = settings
                            pipWindowController.show(pipEngine: pipEngine, settingsStore: tempStore) { [weak self] updatedNorm in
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
                    let refreshedContent = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                    let customExcluded = refreshedContent.windows.filter { win in
                        if let pipID = pipWindowController.windowID, win.windowID == pipID { return true }
                        if let borderID = recordingRegionBorderOverlay.windowID, win.windowID == borderID { return true }
                        return false
                    }
                    filter = SCContentFilter(display: display, excludingWindows: customExcluded)
                }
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
                pipEnabled: suppressCompositorPiP ? false : settings.pipEnabled,
                pipNormalizedRect: initialPiPNorm,
                pipIsCustomPositioned: settings.pipIsCustomPositioned,
                pipImageProvider: { engineRef.latestCompositorCIImage() }
            )
            stateBox.updatePointer(
                location: NSEvent.mouseLocation,
                isPressed: (NSEvent.pressedMouseButtons & 1) != 0
            )

            let writer = try MP4RecordingWriter(
                outputURL: outputURL,
                configuration: exportConfig,
                includeSystemAudio: settings.recordSystemAudio,
                includeMicrophone: settings.recordMicrophone
            )

            let bridge = StreamOutputBridge(writer: writer, stateBox: stateBox) { [weak self] streamError in
                Task { @MainActor [weak self] in
                    self?.errorMessage = "Capture stopped: \(streamError.localizedDescription)"
                    await self?.stopRecording()
                }
            }

            let stream = SCStream(filter: filter, configuration: streamConfig, delegate: bridge)
            try stream.addStreamOutput(bridge, type: .screen, sampleHandlerQueue: videoQueue)
            if settings.recordSystemAudio {
                try stream.addStreamOutput(bridge, type: .audio, sampleHandlerQueue: audioQueue)
            }
            if settings.recordMicrophone {
                try stream.addStreamOutput(bridge, type: .microphone, sampleHandlerQueue: audioQueue)
            }

            try await stream.startCapture()

            self.activeWriter = writer
            self.activeStateBox = stateBox
            self.activeRecordingSettings = settings
            self.activeBridge = bridge
            self.activeStream = stream
            self.keystrokeHUDEnabled = settings.keystrokeHUDEnabled
            self.keystrokeFadeDuration = settings.keystrokeHUDFadeSeconds
            self.isRecording = true
            self.elapsedSeconds = 0
            self.statusMessage = "Recording \(settings.captureMode.displayTitle) at \(settings.youtubeResolution.displayTitle)…"
            if settings.keystrokeHUDEnabled {
                startKeystrokeMonitoring()
            }
            startTimers()
        } catch {
            recordingRegionBorderOverlay.hide()
            releaseScopedFolder()
            errorMessage = error.localizedDescription
            statusMessage = "Could not start recording"
        }
    }

    public func stopRecording() async {
        guard isRecording || activeStream != nil else { return }
        stopTimers()
        recordingRegionBorderOverlay.hide()
        if didShowTemporaryCustomRegionPiP {
            didShowTemporaryCustomRegionPiP = false
            pipWindowController.hide()
            isPiPBubbleVisible = false
        }
        keystrokeMonitor.stop()
        keystrokeOverlay.hide()
        keystrokeHUDState = KeystrokeHUDState()
        isRecording = false
        statusMessage = "Finalizing YouTube MP4…"

        if let stream = activeStream {
            try? await stream.stopCapture()
        }
        activeStream = nil
        activeBridge = nil
        activeStateBox = nil

        let capturedSettings = activeRecordingSettings
        activeRecordingSettings = nil

        if let writer = activeWriter {
            activeWriter = nil
            do {
                let savedURL = try await writer.finish()
                self.lastRecordedURL = savedURL
                self.lastCaptionsSRTURL = nil
                self.statusMessage = "Saved: \(savedURL.lastPathComponent)"
                self.errorMessage = nil
                if let cfg = capturedSettings, cfg.captionsEnabled {
                    await generateCaptions(for: savedURL, settings: cfg)
                }
            } catch {
                self.errorMessage = error.localizedDescription
                self.statusMessage = "Recording did not save"
            }
        }
        releaseScopedFolder()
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
        guard !isGeneratingCaptions else { return }
        isGeneratingCaptions = true
        captionStatusMessage = "Extracting audio & running top-to-bottom BYOK AI captions…"
        defer { isGeneratingCaptions = false }

        do {
            let extracted = try await CaptionAudioExtractor.extractM4A(from: videoURL)
            defer { try? FileManager.default.removeItem(at: extracted.audioURL) }

            let result = try await CaptionFailoverExecutor.runTopToBottom(
                audioFileURL: extracted.audioURL,
                durationSeconds: extracted.durationSeconds,
                slots: settings.captionKeySlots,
                consentGranted: settings.captionsConsentGranted,
                keyLookup: { KeychainKeyStore.shared.readKey(for: $0) },
                client: URLSessionCaptionClient()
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
            do {
                if FileManager.default.fileExists(atPath: destination.path) {
                    try FileManager.default.removeItem(at: destination)
                }
                try FileManager.default.copyItem(at: sourceURL, to: destination)
                statusMessage = "Exported copy: \(destination.lastPathComponent)"
            } catch {
                errorMessage = "Save As failed: \(error.localizedDescription)"
            }
        }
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
        elapsedTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.elapsedSeconds += 1
            }
        }
        pointerPollTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.activeStateBox?.updatePointer(
                    location: NSEvent.mouseLocation,
                    isPressed: (NSEvent.pressedMouseButtons & 1) != 0
                )
                self.tickKeystrokeHUD()
            }
        }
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
    }

    private func releaseScopedFolder() {
        if let scoped = activeScopedFolderURL {
            scoped.stopAccessingSecurityScopedResource()
            activeScopedFolderURL = nil
        }
    }
}
