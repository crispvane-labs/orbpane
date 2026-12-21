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

    public var displayLabel: String {
        if title.isEmpty {
            return appName
        }
        return "\(appName) — \(title)"
    }
}

private final class StreamOutputBridge: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let writer: MP4RecordingWriter
    private let onError: @Sendable (Error) -> Void

    init(writer: MP4RecordingWriter, onError: @escaping @Sendable (Error) -> Void) {
        self.writer = writer
        self.onError = onError
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        switch type {
        case .screen:
            writer.appendVideo(sampleBuffer)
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
    @Published public private(set) var elapsedSeconds: Int = 0
    @Published public private(set) var statusMessage: String = "Ready to record"
    @Published public private(set) var errorMessage: String?
    @Published public private(set) var lastRecordedURL: URL?
    @Published public private(set) var outputFolderURL: URL?

    private let bookmarkStore = OutputFolderBookmarkStore()
    private let regionOverlay = RegionSelectionOverlayController()

    private var rawDisplays: [SCDisplay] = []
    private var rawWindows: [SCWindow] = []
    private var activeStream: SCStream?
    private var activeBridge: StreamOutputBridge?
    private var activeWriter: MP4RecordingWriter?
    private var activeScopedFolderURL: URL?
    private var timer: Timer?

    private let videoQueue = DispatchQueue(label: "com.crispvanelabs.orbpane.sc.video", qos: .userInitiated)
    private let audioQueue = DispatchQueue(label: "com.crispvanelabs.orbpane.sc.audio", qos: .userInitiated)

    public init() {
        self.outputFolderURL = bookmarkStore.resolveFolderURL()
    }

    public var formattedElapsedTime: String {
        let mins = elapsedSeconds / 60
        let secs = elapsedSeconds % 60
        return String(format: "%02d:%02d", mins, secs)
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
            self.windows = filteredWindows.map { win in
                CapturableWindowInfo(
                    id: win.windowID,
                    title: win.title ?? "",
                    appName: win.owningApplication?.applicationName ?? "App"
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
            onConfirm: { [weak self] normalized in
                settingsStore.settings.customRegion = normalized
                settingsStore.settings.captureMode = .customRegion
                self?.statusMessage = "Custom region updated"
            },
            onCancel: { [weak self] in
                self?.statusMessage = "Custom region unchanged"
            }
        )
    }

    public func startRecording(settings: AppSettings) async {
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
            streamConfig.showsCursor = true
            streamConfig.capturesAudio = settings.recordSystemAudio
            streamConfig.captureMicrophone = settings.recordMicrophone
            streamConfig.sampleRate = 48_000
            streamConfig.channelCount = 2

            switch settings.captureMode {
            case .fullScreen:
                guard let display = rawDisplays.first(where: { $0.displayID == selectedDisplayID }) ?? rawDisplays.first else {
                    throw RecordingWriterError.failedToStartWriting("No display selected.")
                }
                filter = SCContentFilter(display: display, excludingWindows: [])

            case .appWindow:
                guard let window = rawWindows.first(where: { $0.windowID == selectedWindowID }) ?? rawWindows.first else {
                    throw RecordingWriterError.failedToStartWriting("No application window selected. Click Refresh Sources.")
                }
                filter = SCContentFilter(desktopIndependentWindow: window)

            case .customRegion:
                guard let display = rawDisplays.first(where: { $0.displayID == selectedDisplayID }) ?? rawDisplays.first else {
                    throw RecordingWriterError.failedToStartWriting("No display selected for Custom Region.")
                }
                filter = SCContentFilter(display: display, excludingWindows: [])
                let displaySize = CGSize(width: display.width, height: display.height)
                streamConfig.sourceRect = CaptureRegionMath.sourceRect(
                    from: settings.customRegion,
                    displaySize: displaySize
                )
            }

            let writer = try MP4RecordingWriter(
                outputURL: outputURL,
                configuration: exportConfig,
                includeSystemAudio: settings.recordSystemAudio,
                includeMicrophone: settings.recordMicrophone
            )

            let bridge = StreamOutputBridge(writer: writer) { [weak self] streamError in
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
            self.activeBridge = bridge
            self.activeStream = stream
            self.isRecording = true
            self.elapsedSeconds = 0
            self.statusMessage = "Recording \(settings.captureMode.displayTitle) at \(settings.youtubeResolution.displayTitle)…"
            startElapsedTimer()
        } catch {
            releaseScopedFolder()
            errorMessage = error.localizedDescription
            statusMessage = "Could not start recording"
        }
    }

    public func stopRecording() async {
        guard isRecording || activeStream != nil else { return }
        stopElapsedTimer()
        isRecording = false
        statusMessage = "Finalizing YouTube MP4…"

        if let stream = activeStream {
            try? await stream.stopCapture()
        }
        activeStream = nil
        activeBridge = nil

        if let writer = activeWriter {
            activeWriter = nil
            do {
                let savedURL = try await writer.finish()
                self.lastRecordedURL = savedURL
                self.statusMessage = "Saved: \(savedURL.lastPathComponent)"
                self.errorMessage = nil
            } catch {
                self.errorMessage = error.localizedDescription
                self.statusMessage = "Recording did not save"
            }
        }
        releaseScopedFolder()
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

    private func startElapsedTimer() {
        stopElapsedTimer()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.elapsedSeconds += 1
            }
        }
    }

    private func stopElapsedTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func releaseScopedFolder() {
        if let scoped = activeScopedFolderURL {
            scoped.stopAccessingSecurityScopedResource()
            activeScopedFolderURL = nil
        }
    }
}
