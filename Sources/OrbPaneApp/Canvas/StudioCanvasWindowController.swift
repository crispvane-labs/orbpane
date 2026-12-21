import AppKit
import SwiftUI
import OrbPaneCore

@MainActor
public final class StudioCanvasWindowController {
    private var window: NSWindow?
    public let noteController = NoteCanvasController()

    public init() {}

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
            onOpenSettings: onOpenSettings
        )

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1120, height: 680),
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
    let onOpenSettings: () -> Void

    @State private var dragStartNormX: Double?
    @State private var dragStartNormY: Double?
    @State private var resizeStartWidth: Double?

    var body: some View {
        let palette = MonochromePalette.forColorScheme(colorScheme)

        VStack(spacing: 0) {
            // Top monochrome Studio Canvas toolbar
            HStack(spacing: 10) {
                MonochromeButton(
                    "Text Mode",
                    isActive: settingsStore.settings.canvasMode == .textMode
                ) {
                    settingsStore.settings.canvasMode = .textMode
                    noteController.focusTopLeftCursor()
                }

                MonochromeButton("Insert Image…", isActive: false) {
                    noteController.insertImageFromPanel()
                }

                MonochromeButton("Insert Video…", isActive: false) {
                    noteController.insertVideoFromPanel()
                }

                MonochromeButton("Clear Note", isActive: false) {
                    noteController.clearNote()
                }

                MonochromeButton("Font & Color Settings", isActive: false, action: onOpenSettings)

                Spacer()

                Text("Auto Font: \(Int(noteController.currentFontSize)) pt")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(palette.primaryText)

                if captureEngine.isRecording {
                    MonochromeButton("Stop Recording (\(captureEngine.formattedElapsedTime))", isActive: true) {
                        Task { await captureEngine.stopRecording() }
                    }
                } else {
                    MonochromeButton("Start Recording", isActive: false) {
                        Task { await captureEngine.startRecording(settings: settingsStore.settings) }
                    }
                }
            }
            .padding(12)
            .background(palette.windowBackground)
            .overlay(Rectangle().frame(height: 1).foregroundStyle(palette.borderColor), alignment: .bottom)

            // Main Canvas Viewport: Scrollable Text Note behind Pinned PiP Webcam Bubble
            GeometryReader { geo in
                ZStack(alignment: .topLeading) {
                    TextModeNoteEditorRepresentable(
                        settingsStore: settingsStore,
                        noteController: noteController,
                        colorScheme: colorScheme
                    )
                    .frame(width: geo.size.width, height: geo.size.height)

                    if settingsStore.settings.pipEnabled {
                        pinnedPiPBubble(in: geo.size, palette: palette)
                    }
                }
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

    private func pinnedPiPBubble(in canvasSize: CGSize, palette: MonochromePalette) -> some View {
        let side = max(120, min(settingsStore.settings.pipNormalizedWidth * canvasSize.width, settingsStore.settings.pipNormalizedHeight * canvasSize.height))
        let posX = min(max(0, settingsStore.settings.pipNormalizedX * canvasSize.width), max(0, canvasSize.width - side))
        let posY = min(max(0, settingsStore.settings.pipNormalizedY * canvasSize.height), max(0, canvasSize.height - side))

        return ZStack(alignment: .bottomTrailing) {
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
                            RoundedRectangle(cornerRadius: side * 0.16, style: .continuous)
                                .fill(Color.black.opacity(0.9))
                                .overlay(
                                    RoundedRectangle(cornerRadius: side * 0.16, style: .continuous)
                                        .stroke(palette.borderColor, lineWidth: 2)
                                )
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

            // Bottom-right resize handle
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
        .offset(x: posX, y: posY)
    }
}
