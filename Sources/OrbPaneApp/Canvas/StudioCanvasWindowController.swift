import AppKit
import SwiftUI
import OrbPaneCore

@MainActor
public final class StudioCanvasWindowController {
    private var window: NSWindow?
    public let noteController = NoteCanvasController()
    public let mediaController = MediaBackdropController()

    public init() {}

    public var windowID: CGWindowID? {
        guard let num = window?.windowNumber, num > 0 else { return nil }
        return CGWindowID(num)
    }

    public func open(
        settingsStore: AppSettingsStore,
        captureEngine: ScreenCaptureEngine,
        onOpenSettings: @escaping () -> Void
    ) {
        if let existing = window {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            if settingsStore.settings.canvasMode == .textMode {
                noteController.focusTopLeftCursor()
            }
            return
        }

        let rootView = StudioCanvasRootView(
            settingsStore: settingsStore,
            captureEngine: captureEngine,
            noteController: noteController,
            mediaController: mediaController,
            getWindowID: { [weak self] in self?.windowID },
            onOpenSettings: onOpenSettings
        )

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1180, height: 700),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "OrbPane Studio Canvas"
        win.isReleasedWhenClosed = false
        win.center()
        win.contentView = NSHostingView(rootView: rootView)
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.window = win
    }
}

private struct StudioCanvasRootView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var settingsStore: AppSettingsStore
    @ObservedObject var captureEngine: ScreenCaptureEngine
    @ObservedObject var noteController: NoteCanvasController
    @ObservedObject var mediaController: MediaBackdropController
    let getWindowID: () -> CGWindowID?
    let onOpenSettings: () -> Void

    @State private var dragStartNormX: Double?
    @State private var dragStartNormY: Double?
    @State private var resizeStartWidth: Double?

    var body: some View {
        let palette = MonochromePalette.forColorScheme(colorScheme)

        VStack(spacing: 0) {
            // Top monochrome Studio Canvas toolbar
            HStack(spacing: 8) {
                MonochromeButton(
                    "Text Mode",
                    isActive: settingsStore.settings.canvasMode == .textMode
                ) {
                    settingsStore.settings.canvasMode = .textMode
                    noteController.focusTopLeftCursor()
                }

                MonochromeButton(
                    "Media Backdrop",
                    isActive: settingsStore.settings.canvasMode == .mediaBackdrop
                ) {
                    settingsStore.settings.canvasMode = .mediaBackdrop
                }

                if settingsStore.settings.canvasMode == .mediaBackdrop {
                    MonochromeButton("Insert Image…", isActive: false) {
                        mediaController.insertImageFromPanel()
                    }
                    MonochromeButton("Insert Video…", isActive: false) {
                        mediaController.insertVideoFromPanel()
                    }
                    if mediaController.mediaKind != .none {
                        MonochromeButton("Clear Media", isActive: false) {
                            mediaController.clearMedia()
                        }
                    }
                } else {
                    MonochromeButton("Insert Image…", isActive: false) {
                        noteController.insertImageFromPanel()
                    }
                    MonochromeButton("Insert Video…", isActive: false) {
                        noteController.insertVideoFromPanel()
                    }
                    MonochromeButton("Clear Note", isActive: false) {
                        noteController.clearNote()
                    }
                }

                MonochromeButton("Settings", isActive: false, action: onOpenSettings)

                Spacer()

                if settingsStore.settings.canvasMode == .textMode {
                    Text("Auto Font: \(Int(noteController.currentFontSize)) pt")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(palette.primaryText)
                }

                if captureEngine.isRecording {
                    MonochromeButton("Stop Recording (\(captureEngine.formattedElapsedTime))", isActive: true) {
                        Task { await captureEngine.stopRecording() }
                    }
                } else {
                    MonochromeButton("Start Recording", isActive: false) {
                        Task {
                            if let winID = getWindowID() {
                                await captureEngine.startRecordingStudioCanvas(
                                    windowID: winID,
                                    settings: settingsStore.settings
                                )
                            } else {
                                await captureEngine.startRecording(settings: settingsStore.settings)
                            }
                        }
                    }
                }
            }
            .padding(12)
            .background(palette.windowBackground)
            .overlay(Rectangle().frame(height: 1).foregroundStyle(palette.borderColor), alignment: .bottom)

            // Main Canvas Viewport: Text Mode OR Media Backdrop behind Pinned PiP Webcam Bubble
            GeometryReader { geo in
                ZStack(alignment: .topLeading) {
                    if settingsStore.settings.canvasMode == .mediaBackdrop {
                        mediaBackdropLayer(size: geo.size, palette: palette)
                    } else {
                        TextModeNoteEditorRepresentable(
                            settingsStore: settingsStore,
                            noteController: noteController,
                            colorScheme: colorScheme
                        )
                        .frame(width: geo.size.width, height: geo.size.height)
                    }

                    if settingsStore.settings.pipEnabled {
                        pinnedPiPBubble(in: geo.size, palette: palette)
                    }
                }
            }

            // Bottom video transport controls when a video is loaded in Media Backdrop mode
            if settingsStore.settings.canvasMode == .mediaBackdrop && mediaController.mediaKind.isVideo {
                HStack(spacing: 10) {
                    MonochromeButton(
                        mediaController.isPlaying ? "Pause Video" : "Play Video",
                        isActive: mediaController.isPlaying
                    ) {
                        mediaController.togglePlayPause()
                    }

                    MonochromeButton("Restart", isActive: false) {
                        mediaController.restartVideo()
                    }

                    MonochromeButton("Loop", isActive: mediaController.isLooping) {
                        mediaController.isLooping.toggle()
                    }

                    MonochromeButton("Mute Video", isActive: mediaController.isMuted) {
                        mediaController.isMuted.toggle()
                    }

                    Slider(
                        value: Binding(
                            get: { mediaController.currentSeconds },
                            set: { mediaController.seek(to: $0) }
                        ),
                        in: 0...max(mediaController.durationSeconds, 1)
                    )

                    Text("\(CanvasMediaValidator.formatTime(mediaController.currentSeconds)) / \(CanvasMediaValidator.formatTime(mediaController.durationSeconds))")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(palette.primaryText)
                        .monospacedDigit()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(palette.windowBackground)
                .overlay(Rectangle().frame(height: 1).foregroundStyle(palette.borderColor), alignment: .top)
            }
        }
        .background(palette.windowBackground)
        .foregroundStyle(palette.primaryText)
        .task {
            if settingsStore.settings.pipEnabled && !captureEngine.pipEngine.isRunning {
                captureEngine.pipEngine.syncConfig(from: settingsStore.settings)
                await captureEngine.pipEngine.start()
            }
        }
    }

    @ViewBuilder
    private func mediaBackdropLayer(size: CGSize, palette: MonochromePalette) -> some View {
        ZStack {
            palette.windowBackground

            switch mediaController.mediaKind {
            case .image:
                if let img = mediaController.loadedImage {
                    Image(nsImage: img)
                        .resizable()
                        .scaledToFit()
                        .frame(width: size.width, height: size.height)
                }

            case .video:
                if let player = mediaController.player {
                    CanvasAVPlayerRepresentable(player: player)
                        .frame(width: size.width, height: size.height)
                }

            case .none:
                VStack(spacing: 14) {
                    Text("Canvas Media Backdrop")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(palette.primaryText)
                    Text(mediaController.statusMessage)
                        .font(.system(size: 13))
                        .foregroundStyle(palette.secondaryText)
                    HStack(spacing: 12) {
                        MonochromeButton("Insert Image…", isActive: false) {
                            mediaController.insertImageFromPanel()
                        }
                        MonochromeButton("Insert Video…", isActive: false) {
                            mediaController.insertVideoFromPanel()
                        }
                    }
                }
                .padding(24)
            }
        }
        .frame(width: size.width, height: size.height)
    }

    private func pinnedPiPBubble(in canvasSize: CGSize, palette: MonochromePalette) -> some View {
        let side = max(120, min(settingsStore.settings.pipNormalizedWidth * canvasSize.width, settingsStore.settings.pipNormalizedHeight * canvasSize.height))
        let showPagingControls = (settingsStore.settings.canvasMode == .textMode) && noteController.hasOverflowPages
        let accessoryWidth: CGFloat = showPagingControls ? 84 : 0
        let totalWidth = side + accessoryWidth
        let bubbleX = min(max(accessoryWidth, settingsStore.settings.pipNormalizedX * canvasSize.width), max(accessoryWidth, canvasSize.width - side))
        let groupX = max(0, bubbleX - accessoryWidth)
        let posY = min(max(0, settingsStore.settings.pipNormalizedY * canvasSize.height), max(0, canvasSize.height - side))

        return HStack(alignment: .center, spacing: 8) {
            if showPagingControls {
                VStack(spacing: 8) {
                    MonochromeButton("Prev", isActive: false) {
                        noteController.pageUp()
                    }
                    MonochromeButton("Next", isActive: false) {
                        noteController.pageDown()
                    }
                }
                .frame(width: 76)
            }

            ZStack(alignment: .bottomTrailing) {
                Group {
                    if let cg = captureEngine.pipEngine.previewImage {
                        Image(decorative: cg, scale: 1.0)
                            .resizable()
                            .scaledToFill()
                    } else {
                        ZStack {
                            if settingsStore.settings.pipShape == .circle {
                                Circle()
                                    .fill(Color.black.opacity(0.9))
                                    .overlay(Circle().stroke(palette.borderColor, lineWidth: 2))
                            } else {
                                Rectangle()
                                    .fill(Color.black.opacity(0.9))
                                    .overlay(Rectangle().stroke(palette.borderColor, lineWidth: 2))
                            }
                            Text("PiP Bubble")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(Color.white)
                        }
                    }
                }
                .frame(width: side, height: side)
                .gesture(
                    DragGesture()
                        .onChanged { value in
                            if dragStartNormX == nil {
                                dragStartNormX = settingsStore.settings.pipNormalizedX
                                dragStartNormY = settingsStore.settings.pipNormalizedY
                            }
                            let baseX = dragStartNormX ?? settingsStore.settings.pipNormalizedX
                            let baseY = dragStartNormY ?? settingsStore.settings.pipNormalizedY
                            let nextX = baseX + Double(value.translation.width / max(canvasSize.width, 1))
                            let nextY = baseY + Double(value.translation.height / max(canvasSize.height, 1))
                            let clamped = NormalizedPiPRect(
                                x: nextX,
                                y: nextY,
                                width: settingsStore.settings.pipNormalizedWidth,
                                height: settingsStore.settings.pipNormalizedHeight
                            )
                            settingsStore.settings.pipNormalizedX = clamped.x
                            settingsStore.settings.pipNormalizedY = clamped.y
                        }
                        .onEnded { _ in
                            dragStartNormX = nil
                            dragStartNormY = nil
                        }
                )

                Circle()
                    .fill(palette.buttonBackground)
                    .overlay(Circle().stroke(palette.buttonForeground, lineWidth: 1.5))
                    .frame(width: 22, height: 22)
                    .overlay(
                        Text("⤢")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(palette.buttonForeground)
                    )
                    .gesture(
                        DragGesture()
                            .onChanged { value in
                                if resizeStartWidth == nil {
                                    resizeStartWidth = settingsStore.settings.pipNormalizedWidth
                                }
                                let delta = max(value.translation.width, value.translation.height) / max(canvasSize.width, 1)
                                let nextW = (resizeStartWidth ?? 0.2) + Double(delta)
                                let clamped = NormalizedPiPRect(
                                    x: settingsStore.settings.pipNormalizedX,
                                    y: settingsStore.settings.pipNormalizedY,
                                    width: nextW,
                                    height: nextW * Double(canvasSize.width / max(canvasSize.height, 1))
                                )
                                settingsStore.settings.pipNormalizedWidth = clamped.width
                                settingsStore.settings.pipNormalizedHeight = clamped.height
                            }
                            .onEnded { _ in
                                resizeStartWidth = nil
                            }
                    )
            }
            .frame(width: side, height: side)
        }
        .frame(width: totalWidth, height: side)
        .offset(x: groupX, y: posY)
    }
}
