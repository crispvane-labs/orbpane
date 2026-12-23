import AppKit
import SwiftUI
import AVKit
import WebKit
import OrbPaneCore

/// Floating NSPanel holding Prev / Next buttons to the left of the Studio Canvas PiP bubble.
/// Because it is a separate NSPanel (not part of the Studio Canvas NSWindow), it stays
/// visible and clickable for the user during recording while NEVER being captured into the .mp4!
@MainActor
public final class NotePagingOverlayPanelController {
    private var panel: NSPanel?

    public init() {}

    public func update(
        visible: Bool,
        anchorScreenOrigin: NSPoint,
        noteController: NoteCanvasController
    ) {
        guard visible else {
            hide()
            return
        }

        let size = NSSize(width: 82, height: 86)
        let frame = NSRect(origin: anchorScreenOrigin, size: size)

        if let existing = panel {
            existing.setFrame(frame, display: true)
            if !existing.isVisible {
                existing.orderFrontRegardless()
            }
            return
        }

        let newPanel = NSPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.level = .floating
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        newPanel.hasShadow = false
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        newPanel.contentView = NSHostingView(
            rootView: NotePagingPanelView(noteController: noteController)
        )
        newPanel.orderFrontRegardless()
        self.panel = newPanel
    }

    public func hide() {
        panel?.orderOut(nil)
    }
}

private struct NotePagingPanelView: View {
    @ObservedObject var noteController: NoteCanvasController

    var body: some View {
        VStack(spacing: 8) {
            MonochromeButton("Prev", isActive: false) {
                noteController.pageUp()
            }
            MonochromeButton("Next", isActive: false) {
                noteController.pageDown()
            }
        }
        .frame(width: 82, height: 86)
    }
}

@MainActor
public final class StudioCanvasWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private weak var activeCaptureEngine: ScreenCaptureEngine?
    private weak var activeSettingsStore: AppSettingsStore?
    public let noteController = NoteCanvasController()
    public let mediaController = MediaBackdropController()
    private let pagingPanelController = NotePagingOverlayPanelController()

    public override init() {
        super.init()
    }

    public var windowID: CGWindowID? {
        guard let num = window?.windowNumber, num > 0 else { return nil }
        return CGWindowID(num)
    }

    public func windowWillClose(_ notification: Notification) {
        pagingPanelController.hide()
        noteController.pauseAllPlayback()
        mediaController.pauseAllPlayback()

        // Drop the view tree: YouTube web views would keep playing (and stay connected) in a hidden
        // window. Text, slides and objects live in the controllers and are shown again by `open`.
        let closing = window
        window = nil
        Task { @MainActor in closing?.contentView = nil }

        if let engine = activeCaptureEngine {
            engine.isStudioCanvasOpen = false
            let store = activeSettingsStore
            Task { @MainActor in
                if engine.isRecordingStudioCanvas {
                    await engine.stopRecording(interruption: "The Studio Canvas window was closed.")
                }
                if let store {
                    await engine.syncPiPVisibility(settingsStore: store)
                }
            }
        }
    }

    public func syncPagingOverlay(
        visible: Bool,
        pipLeftInContent: CGFloat,
        pipMidYInContent: CGFloat
    ) {
        guard visible, let win = window, win.isVisible else {
            pagingPanelController.hide()
            return
        }
        let contentRectInScreen = win.convertToScreen(win.contentLayoutRect)
        let screenX = contentRectInScreen.origin.x + max(4, pipLeftInContent - 90)
        // SwiftUI Y is top-down inside content view; AppKit screen Y is bottom-up
        let screenMidY = contentRectInScreen.maxY - pipMidYInContent
        let screenY = screenMidY - 43.0
        pagingPanelController.update(
            visible: true,
            anchorScreenOrigin: NSPoint(x: screenX, y: screenY),
            noteController: noteController
        )
    }

    public func open(
        settingsStore: AppSettingsStore,
        captureEngine: ScreenCaptureEngine,
        onOpenSettings: @escaping () -> Void
    ) {
        self.activeCaptureEngine = captureEngine
        self.activeSettingsStore = settingsStore
        captureEngine.isStudioCanvasOpen = true
        captureEngine.hideFloatingPiPWindowOnly()

        if settingsStore.settings.canvasMode == .screenCapture {
            settingsStore.settings.canvasMode = .textMode
        }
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
            pipEngine: captureEngine.pipEngine,
            noteController: noteController,
            mediaController: mediaController,
            getWindowID: { [weak self] in self?.windowID },
            onSyncPagingOverlay: { [weak self] visible, leftX, midY in
                self?.syncPagingOverlay(visible: visible, pipLeftInContent: leftX, pipMidYInContent: midY)
            },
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
        win.delegate = self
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
    /// Deliberately not observed: it publishes a new image for every camera frame, which would rebuild the
    /// whole canvas and lay out all text about 30 times a second. `LiveDraggablePiPBubbleView` observes it.
    let pipEngine: WebcamPiPEngine
    @ObservedObject var noteController: NoteCanvasController
    @ObservedObject var mediaController: MediaBackdropController
    let getWindowID: () -> CGWindowID?
    let onSyncPagingOverlay: (Bool, CGFloat, CGFloat) -> Void
    let onOpenSettings: () -> Void

    @State private var revealedToolbarMode: CanvasMode = .textMode
    @State private var showYouTubePicker: Bool = false
    @State private var showTextConnectorsPopover: Bool = false
    @State private var showTextMediaPopover: Bool = false
    @State private var showTextShapesPopover: Bool = false
    @State private var showClearCanvasPopover: Bool = false
    @State private var showSlideConnectorsPopover: Bool = false
    @State private var showSlideMediaPopover: Bool = false
    @State private var showSlideShapesPopover: Bool = false
    @State private var showClearSlidePopover: Bool = false
    @State private var youtubeQueryInput: String = ""
    @State private var youtubeSearchResults: [YouTubeSearchResult] = []
    @State private var isSearchingYouTube: Bool = false
    @State private var youtubeError: String?

    var body: some View {
        let palette = MonochromePalette.forColorScheme(colorScheme)

        VStack(spacing: 0) {
            // Top monochrome Studio Canvas toolbar — uniform single-line buttons on two clean rows:
            // Row 1 = Text Mode & Slides (+ PiP Bubble On/Off & Start/Stop Recording on right)
            // Row 2 = Nested buttons for the active mode (alphabetical) + Add Slide / Delete Slide on right for Slides
            VStack(alignment: .leading, spacing: 8) {
                // Row 1: Master Mode Buttons + Recording Controls
                HStack(spacing: 8) {
                    MonochromeButton(
                        "Text Mode",
                        isActive: revealedToolbarMode == .textMode,
                        minWidth: 106
                    ) {
                        revealedToolbarMode = .textMode
                        mediaController.pauseAllPlayback()
                        settingsStore.settings.canvasMode = .textMode
                        noteController.focusTopLeftCursor()
                    }

                    MonochromeButton(
                        "Slides",
                        isActive: revealedToolbarMode == .mediaBackdrop,
                        minWidth: 106
                    ) {
                        revealedToolbarMode = .mediaBackdrop
                        noteController.pauseAllPlayback()
                        settingsStore.settings.canvasMode = .mediaBackdrop
                        showYouTubePicker = false
                        onSyncPagingOverlay(false, 0, 0)
                    }

                    Spacer()

                    MonochromeButton(
                        settingsStore.settings.pipEnabled ? "PiP Bubble On" : "PiP Bubble Off",
                        isActive: settingsStore.settings.pipEnabled,
                        minWidth: 132
                    ) {
                        settingsStore.settings.pipEnabled.toggle()
                        Task { await captureEngine.syncPiPVisibility(settingsStore: settingsStore) }
                        noteController.refreshExclusionAndFont?()
                    }

                    if let remaining = captureEngine.countdownSecondsRemaining {
                        MonochromeButton("Cancel Timer (\(remaining)s)", isActive: false, minWidth: 132) {
                            captureEngine.cancelCountdown()
                        }
                    } else if captureEngine.isRecording {
                        MonochromeButton("Stop Recording (\(captureEngine.formattedElapsedTime))", isActive: false, minWidth: 132) {
                            Task { await captureEngine.stopRecording() }
                        }
                    } else {
                        MonochromeButton("Start Recording", isActive: false, minWidth: 132) {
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

                // Row 2: Nested Action Buttons (All directly on ground zero of the window — no horizontal scrolling)
                HStack(spacing: 8) {
                    if revealedToolbarMode == .textMode {
                        clearConfirmationPopoverButton(
                            title: "Clear Canvas ⌄",
                            isPresented: $showClearCanvasPopover,
                            palette: palette
                        ) {
                            noteController.clearNote()
                        }
                        insertConnectorsPopoverButton(
                            isPresented: $showTextConnectorsPopover,
                            palette: palette,
                            onInsertArrow: { style in noteController.insertArrow(style: style) },
                            onInsertLine: { noteController.insertLine() }
                        )
                        insertMediaPopoverButton(
                            isPresented: $showTextMediaPopover,
                            includeBackdrop: false,
                            palette: palette,
                            onInsertBackdrop: {},
                            onInsertDrawing: { noteController.insertDrawing() },
                            onInsertImage: { noteController.insertImageFromPanel() },
                            onInsertVideo: { noteController.insertVideoFromPanel() },
                            onInsertYouTube: {
                                settingsStore.settings.canvasMode = .textMode
                                youtubeError = nil
                                showYouTubePicker.toggle()
                            }
                        )
                        insertShapesPopoverButton(
                            isPresented: $showTextShapesPopover,
                            palette: palette,
                            onSelectShape: { kind in noteController.insertShape(kind: kind) },
                            onInsertTextbox: { noteController.insertTextbox() }
                        )
                    } else {
                        MonochromeButton("Add Slide", isActive: false, minWidth: 112) {
                            mediaController.addSlide(maxLimit: settingsStore.settings.maxSlidesLimit)
                        }
                        clearConfirmationPopoverButton(
                            title: "Clear Slide ⌄",
                            isPresented: $showClearSlidePopover,
                            palette: palette
                        ) {
                            mediaController.clearMedia()
                        }
                        MonochromeButton("Delete Slide", isActive: false, minWidth: 112) {
                            mediaController.deleteCurrentSlide()
                        }
                        insertConnectorsPopoverButton(
                            isPresented: $showSlideConnectorsPopover,
                            palette: palette,
                            onInsertArrow: { style in mediaController.insertArrowOnCurrentSlide(style: style) },
                            onInsertLine: { mediaController.insertLineOnCurrentSlide() }
                        )
                        insertMediaPopoverButton(
                            isPresented: $showSlideMediaPopover,
                            includeBackdrop: true,
                            palette: palette,
                            onInsertBackdrop: { mediaController.insertAnyBackdropMediaFromPanel() },
                            onInsertDrawing: { mediaController.insertDrawingOnCurrentSlide() },
                            onInsertImage: { mediaController.insertEmbeddedImageOnCurrentSlide() },
                            onInsertVideo: { mediaController.insertEmbeddedVideoOnCurrentSlide() },
                            onInsertYouTube: {
                                settingsStore.settings.canvasMode = .mediaBackdrop
                                youtubeError = nil
                                showYouTubePicker.toggle()
                            }
                        )
                        insertShapesPopoverButton(
                            isPresented: $showSlideShapesPopover,
                            palette: palette,
                            onSelectShape: { kind in mediaController.insertShapeOnCurrentSlide(kind: kind) },
                            onInsertTextbox: { mediaController.insertTextboxOnCurrentSlide() }
                        )
                    }

                    Spacer()
                }
            }
            .padding(12)
            .background(palette.windowBackground)
            .overlay(Rectangle().frame(height: 1).foregroundStyle(palette.borderColor), alignment: .bottom)
            .zIndex(10)

            if let activeLimitNotice = noteController.limitNotice ?? mediaController.limitNotice {
                HStack(spacing: 10) {
                    Text(activeLimitNotice)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(palette.primaryText)
                    Spacer()
                    MonochromeButton("Dismiss", isActive: false) {
                        noteController.limitNotice = nil
                        mediaController.limitNotice = nil
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(palette.windowBackground)
                .overlay(Rectangle().frame(height: 1).foregroundStyle(palette.borderColor), alignment: .bottom)
            }

            if showYouTubePicker {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        ZStack(alignment: .leading) {
                            if youtubeQueryInput.isEmpty {
                                Text("Paste YouTube URL or type keywords to search YouTube…")
                                    .font(.system(size: 13))
                                    .foregroundStyle(Color.white)
                                    .allowsHitTesting(false)
                            }
                            TextField("", text: $youtubeQueryInput)
                                .textFieldStyle(.plain)
                                .font(.system(size: 13))
                                .foregroundStyle(Color.white)
                                .onSubmit {
                                    runYouTubeSearchOrInsert()
                                }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.black)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(palette.borderColor, lineWidth: 1.25)
                        )

                        MonochromeButton(isSearchingYouTube ? "Searching…" : "Search / Embed", isActive: isSearchingYouTube) {
                            runYouTubeSearchOrInsert()
                        }

                        MonochromeButton("Close", isActive: false) {
                            showYouTubePicker = false
                            youtubeError = nil
                        }
                    }

                    if let ytErr = youtubeError {
                        Text(ytErr)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(palette.primaryText)
                    }

                    if !youtubeSearchResults.isEmpty {
                        ScrollView(.horizontal, showsIndicators: true) {
                            HStack(spacing: 12) {
                                ForEach(youtubeSearchResults) { item in
                                    VStack(alignment: .leading, spacing: 6) {
                                        if let thumb = item.thumbnailURL {
                                            AsyncImage(url: thumb) { phase in
                                                switch phase {
                                                case .success(let img):
                                                    img.resizable().scaledToFill()
                                                default:
                                                    Rectangle().fill(palette.borderColor.opacity(0.15))
                                                }
                                            }
                                            .frame(width: 200, height: 112)
                                            .clipped()
                                        }
                                        Text(item.title)
                                            .font(.system(size: 12, weight: .bold))
                                            .foregroundStyle(palette.primaryText)
                                            .lineLimit(2)
                                        Text(item.duration.isEmpty ? item.channel : "\(item.channel) • \(item.duration)")
                                            .font(.system(size: 11))
                                            .foregroundStyle(palette.secondaryText)
                                            .lineLimit(1)
                                        MonochromeButton("Insert Video", isActive: false) {
                                            if insertYouTubeIntoActiveCanvasMode(item.watchURL) {
                                                showYouTubePicker = false
                                                youtubeSearchResults = []
                                                youtubeQueryInput = ""
                                                youtubeError = nil
                                            }
                                        }
                                    }
                                    .padding(10)
                                    .frame(width: 220, alignment: .leading)
                                    .background(palette.windowBackground)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .stroke(palette.borderColor, lineWidth: 1)
                                    )
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(palette.windowBackground)
                .overlay(Rectangle().frame(height: 1).foregroundStyle(palette.borderColor), alignment: .bottom)
            }

            // Main Canvas Viewport: Text Mode OR Google Slides–style Deck, under Live Pinned PiP Bubble
            GeometryReader { geo in
                ZStack(alignment: .topLeading) {
                    if settingsStore.settings.canvasMode == .mediaBackdrop {
                        HStack(spacing: 0) {
                            // Google Slides–style left filmstrip sidebar
                            slidesFilmstripSidebar(palette: palette)
                                .frame(width: 156, height: geo.size.height)

                            let slideStageSize = CGSize(
                                width: max(200, geo.size.width - 156),
                                height: geo.size.height
                            )
                            ZStack(alignment: .topLeading) {
                                mediaBackdropLayer(size: slideStageSize, palette: palette)

                                // Non-scrolling, 17 pt–min auto-scaling Slide Text layer (wraps around PiP & embedded objects)
                                SlideTextEditorRepresentable(
                                    settingsStore: settingsStore,
                                    mediaController: mediaController,
                                    stageSize: slideStageSize,
                                    fullCanvasSize: geo.size,
                                    sidebarWidth: 156,
                                    colorScheme: colorScheme
                                )
                                .frame(width: slideStageSize.width, height: slideStageSize.height)

                                ForEach(mediaController.currentSlideEmbeddedObjects) { obj in
                                    DraggableEmbeddedObjectView(
                                        object: obj,
                                        scrollOffsetY: 0,
                                        canvasSize: slideStageSize,
                                        clampVerticallyToCanvas: true,
                                        isRecording: captureEngine.isRecording,
                                        image: mediaController.slideHighResImages[obj.id],
                                        player: mediaController.slideVideoPlayers[obj.id],
                                        onUpdateFrame: { x, y, w, h in
                                            mediaController.updateSlideObjectFrame(id: obj.id, docX: x, docY: y, width: w, height: h)
                                        },
                                        onUpdateRotation: { deg in
                                            mediaController.updateSlideObjectRotation(id: obj.id, degrees: deg)
                                        },
                                        onUpdateTextbox: { newText in
                                            mediaController.updateSlideTextboxContent(id: obj.id, text: newText)
                                        },
                                        onUpdateTextboxBorders: { transform in
                                            mediaController.updateSlideTextboxBorders(id: obj.id, transform: transform)
                                        },
                                        onSetShapeFilled: { filled in
                                            mediaController.setSlideShapeFilled(id: obj.id, isFilled: filled)
                                        },
                                        onUpdateDrawing: { newData in
                                            mediaController.updateSlideDrawing(id: obj.id, data: newData)
                                        },
                                        onSetDrawingFrameVisible: { visible in
                                            mediaController.setSlideDrawingFrameVisible(id: obj.id, visible: visible)
                                        },
                                        onReorderLayer: { action in
                                            mediaController.reorderSlideObject(id: obj.id, action: action)
                                        },
                                        onRemove: {
                                            mediaController.removeSlideObject(id: obj.id)
                                        },
                                        fontFamilyRaw: settingsStore.settings.textFontFamily,
                                        fontColorHex: settingsStore.settings.textFontColorHex,
                                        colorScheme: colorScheme,
                                        palette: palette
                                    )
                                }
                            }
                            .frame(width: slideStageSize.width, height: slideStageSize.height)
                            .clipped()
                            .contentShape(Rectangle())
                        }
                    } else {
                        TextModeNoteEditorRepresentable(
                            settingsStore: settingsStore,
                            noteController: noteController,
                            colorScheme: colorScheme
                        )
                        .frame(width: geo.size.width, height: geo.size.height)

                        // Blogger/Squarespace-style draggable & resizable embedded objects (360° text wrap)
                        ForEach(noteController.embeddedObjects) { obj in
                            DraggableEmbeddedObjectView(
                                object: obj,
                                scrollOffsetY: noteController.scrollOffsetY,
                                canvasSize: geo.size,
                                clampVerticallyToCanvas: false,
                                isRecording: captureEngine.isRecording,
                                image: noteController.highResImages[obj.id],
                                player: noteController.videoPlayers[obj.id],
                                onUpdateFrame: { x, y, w, h in
                                    noteController.updateObjectFrame(id: obj.id, docX: x, docY: y, width: w, height: h)
                                },
                                onUpdateRotation: { deg in
                                    noteController.updateObjectRotation(id: obj.id, degrees: deg)
                                },
                                onUpdateTextbox: { newText in
                                    noteController.updateTextboxContent(id: obj.id, text: newText)
                                },
                                onUpdateTextboxBorders: { transform in
                                    noteController.updateTextboxBorders(id: obj.id, transform: transform)
                                },
                                onSetShapeFilled: { filled in
                                    noteController.setShapeFilled(id: obj.id, isFilled: filled)
                                },
                                onUpdateDrawing: { newData in
                                    noteController.updateDrawing(id: obj.id, data: newData)
                                },
                                onSetDrawingFrameVisible: { visible in
                                    noteController.setDrawingFrameVisible(id: obj.id, visible: visible)
                                },
                                onReorderLayer: { action in
                                    noteController.reorderObject(id: obj.id, action: action)
                                },
                                onRemove: {
                                    noteController.removeObject(id: obj.id)
                                },
                                fontFamilyRaw: settingsStore.settings.textFontFamily,
                                fontColorHex: settingsStore.settings.textFontColorHex,
                                colorScheme: colorScheme,
                                palette: palette
                            )
                        }
                    }

                    if settingsStore.settings.pipEnabled {
                        LiveDraggablePiPBubbleView(
                            canvasSize: geo.size,
                            isRecording: captureEngine.isRecording,
                            settingsStore: settingsStore,
                            pipEngine: pipEngine,
                            noteController: noteController,
                            onSyncPagingOverlay: onSyncPagingOverlay,
                            palette: palette
                        )
                    }
                }
                .coordinateSpace(name: "studioCanvas")
                .clipped()
                .contentShape(Rectangle())
            }
            .zIndex(1)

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
            revealedToolbarMode = (settingsStore.settings.canvasMode == .mediaBackdrop) ? .mediaBackdrop : .textMode
            if settingsStore.settings.pipEnabled && !pipEngine.isRunning {
                pipEngine.syncConfig(from: settingsStore.settings)
                await pipEngine.start()
            }
        }
    }

    private func clearConfirmationPopoverButton(
        title: String,
        isPresented: Binding<Bool>,
        palette: MonochromePalette,
        onConfirm: @escaping () -> Void
    ) -> some View {
        MonochromeButton(title, isActive: isPresented.wrappedValue, minWidth: 124) {
            isPresented.wrappedValue.toggle()
        }
        .popover(isPresented: isPresented, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                MonochromeButton("Confirm to Clear", isActive: false, minWidth: 156) {
                    isPresented.wrappedValue = false
                    onConfirm()
                }
            }
            .padding(10)
            .background(palette.windowBackground)
        }
    }

    private func insertConnectorsPopoverButton(
        isPresented: Binding<Bool>,
        palette: MonochromePalette,
        onInsertArrow: @escaping (CanvasArrowStyle) -> Void,
        onInsertLine: @escaping () -> Void
    ) -> some View {
        MonochromeButton("Insert Connectors ⌄", isActive: isPresented.wrappedValue, minWidth: 146) {
            isPresented.wrappedValue.toggle()
        }
        .popover(isPresented: isPresented, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                MonochromeButton("Insert Arrow (Double Head)", isActive: false, minWidth: 210) {
                    onInsertArrow(.doubleHead)
                    isPresented.wrappedValue = false
                }
                MonochromeButton("Insert Arrow (Single Head)", isActive: false, minWidth: 210) {
                    onInsertArrow(.singleHead)
                    isPresented.wrappedValue = false
                }
                MonochromeButton("Insert Line", isActive: false, minWidth: 210) {
                    onInsertLine()
                    isPresented.wrappedValue = false
                }
            }
            .padding(10)
            .background(palette.windowBackground)
        }
    }

    private func insertMediaPopoverButton(
        isPresented: Binding<Bool>,
        includeBackdrop: Bool,
        palette: MonochromePalette,
        onInsertBackdrop: @escaping () -> Void,
        onInsertDrawing: @escaping () -> Void,
        onInsertImage: @escaping () -> Void,
        onInsertVideo: @escaping () -> Void,
        onInsertYouTube: @escaping () -> Void
    ) -> some View {
        MonochromeButton("Insert Media ⌄", isActive: isPresented.wrappedValue, minWidth: 132) {
            isPresented.wrappedValue.toggle()
        }
        .popover(isPresented: isPresented, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                if includeBackdrop {
                    MonochromeButton("Insert Backdrop", isActive: false, minWidth: 164) {
                        isPresented.wrappedValue = false
                        onInsertBackdrop()
                    }
                }
                MonochromeButton("Insert Drawing", isActive: false, minWidth: 164) {
                    isPresented.wrappedValue = false
                    onInsertDrawing()
                }
                MonochromeButton("Insert Image", isActive: false, minWidth: 164) {
                    isPresented.wrappedValue = false
                    onInsertImage()
                }
                MonochromeButton("Insert Video", isActive: false, minWidth: 164) {
                    isPresented.wrappedValue = false
                    onInsertVideo()
                }
                MonochromeButton("Insert YouTube", isActive: false, minWidth: 164) {
                    isPresented.wrappedValue = false
                    onInsertYouTube()
                }
            }
            .padding(10)
            .background(palette.windowBackground)
        }
    }

    private func insertShapesPopoverButton(
        isPresented: Binding<Bool>,
        palette: MonochromePalette,
        onSelectShape: @escaping (CanvasShapeKind) -> Void,
        onInsertTextbox: @escaping () -> Void
    ) -> some View {
        MonochromeButton("Insert Shapes ⌄", isActive: isPresented.wrappedValue, minWidth: 132) {
            isPresented.wrappedValue.toggle()
        }
        .popover(isPresented: isPresented, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                MonochromeButton("Circle", isActive: false, minWidth: 150) {
                    onSelectShape(.circle)
                    isPresented.wrappedValue = false
                }
                MonochromeButton("Diamond", isActive: false, minWidth: 150) {
                    onSelectShape(.diamond)
                    isPresented.wrappedValue = false
                }
                MonochromeButton("Rectangle", isActive: false, minWidth: 150) {
                    onSelectShape(.rectangle)
                    isPresented.wrappedValue = false
                }
                MonochromeButton("Textbox", isActive: false, minWidth: 150) {
                    onInsertTextbox()
                    isPresented.wrappedValue = false
                }
                MonochromeButton("Triangle", isActive: false, minWidth: 150) {
                    onSelectShape(.triangle)
                    isPresented.wrappedValue = false
                }
            }
            .padding(10)
            .background(palette.windowBackground)
        }
    }

    private func insertYouTubeIntoActiveCanvasMode(_ rawURL: String) -> Bool {
        if settingsStore.settings.canvasMode == .mediaBackdrop {
            let ok = mediaController.insertYouTubeOnCurrentSlide(rawURL)
            if !ok, let limitErr = mediaController.limitNotice {
                youtubeError = limitErr
            }
            return ok
        } else {
            let ok = noteController.insertYouTubeURL(rawURL)
            if !ok, let limitErr = noteController.limitNotice {
                youtubeError = limitErr
            }
            return ok
        }
    }

    private func runYouTubeSearchOrInsert() {
        let trimmed = youtubeQueryInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            youtubeError = "Paste a YouTube link or enter keywords to search."
            return
        }
        // Direct YouTube link -> embed immediately
        if YouTubeURLParser.parse(trimmed) != nil {
            if insertYouTubeIntoActiveCanvasMode(trimmed) {
                youtubeQueryInput = ""
                youtubeSearchResults = []
                youtubeError = nil
                showYouTubePicker = false
            }
            return
        }
        // Otherwise search YouTube by keywords
        isSearchingYouTube = true
        youtubeError = nil
        Task { @MainActor in
            defer { isSearchingYouTube = false }
            do {
                youtubeSearchResults = try await YouTubeSearchService.search(query: trimmed)
            } catch {
                youtubeSearchResults = []
                youtubeError = error.localizedDescription
            }
        }
    }

    @ViewBuilder
    private func slidesFilmstripSidebar(palette: MonochromePalette) -> some View {
        ScrollView {
            VStack(spacing: 10) {
                ForEach(Array(mediaController.slideDeck.slides.enumerated()), id: \.element.id) { idx, slide in
                    let isSelected = (idx == mediaController.slideDeck.selectedIndex)
                    Button {
                        mediaController.selectSlide(at: idx)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 4) {
                                Text(isSelected ? "✓ Slide \(idx + 1)" : "Slide \(idx + 1)")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(isSelected ? palette.primaryText : palette.buttonForeground)
                                Spacer()
                                if !slide.embeddedObjects.isEmpty {
                                    Text("\(slide.embeddedObjects.count)")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(isSelected ? palette.secondaryText : palette.buttonForeground)
                                }
                            }
                            ZStack {
                                Rectangle()
                                    .fill(palette.windowBackground)
                                    .frame(height: 68)
                                if let thumb = mediaController.slideThumbnails[slide.id] {
                                    Image(nsImage: thumb)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(height: 68)
                                        .clipped()
                                } else if slide.backdropKind.isVideo {
                                    Text("Video Slide")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(palette.primaryText)
                                } else if !slide.embeddedObjects.isEmpty {
                                    Text("\(slide.embeddedObjects.count) Item(s)")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(palette.primaryText)
                                } else {
                                    Text("Blank")
                                        .font(.system(size: 10))
                                        .foregroundStyle(palette.secondaryText)
                                }
                            }
                            .overlay(Rectangle().stroke(palette.borderColor, lineWidth: 1))
                        }
                        .padding(6)
                        .background(isSelected ? palette.windowBackground : palette.buttonBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(palette.borderColor, lineWidth: isSelected ? 1.75 : 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(8)
        }
        .background(palette.windowBackground)
        .overlay(Rectangle().frame(width: 1).foregroundStyle(palette.borderColor), alignment: .trailing)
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
                        .interpolation(.high)
                        .antialiased(true)
                        .scaledToFill()
                        .frame(width: size.width, height: size.height)
                        .clipped()
                        .contentShape(Rectangle())
                        .allowsHitTesting(false)
                }

            case .video:
                if let player = mediaController.player {
                    CanvasAVPlayerRepresentable(player: player, videoGravity: .resizeAspectFill)
                        .frame(width: size.width, height: size.height)
                        .clipped()
                        .contentShape(Rectangle())
                        .allowsHitTesting(false)
                }

            case .none:
                EmptyView()
            }
        }
        .frame(width: size.width, height: size.height)
    }
}

/// Dedicated live-observing PiP bubble overlay inside Studio Canvas so 30 fps webcam frames,
/// free repositioning anywhere on the canvas, and corner resizing work smoothly in real time.
private struct LiveDraggablePiPBubbleView: View {
    let canvasSize: CGSize
    let isRecording: Bool
    @ObservedObject var settingsStore: AppSettingsStore
    @ObservedObject var pipEngine: WebcamPiPEngine
    @ObservedObject var noteController: NoteCanvasController
    let onSyncPagingOverlay: (Bool, CGFloat, CGFloat) -> Void
    let palette: MonochromePalette

    @State private var dragStartX: CGFloat?
    @State private var dragStartY: CGFloat?
    @State private var resizeStartSide: CGFloat?

    var body: some View {
        let showPagingControls = (settingsStore.settings.canvasMode == .textMode) && noteController.hasOverflowPages
        let accessoryWidth: CGFloat = showPagingControls ? 88 : 0
        let norm = NormalizedPiPRect(
            x: settingsStore.settings.pipNormalizedX,
            y: settingsStore.settings.pipNormalizedY,
            width: settingsStore.settings.pipNormalizedWidth,
            height: settingsStore.settings.pipNormalizedHeight
        )
        let bounded = PiPGeometryMath.boundedFrame(
            in: canvasSize,
            normalized: norm,
            isCustomPositioned: settingsStore.settings.pipIsCustomPositioned,
            margin: 16,
            minSide: 110
        )
        let side = bounded.width
        let bubbleX = min(max(accessoryWidth, bounded.origin.x), max(accessoryWidth, canvasSize.width - side))
        let topY = min(max(0, bounded.origin.y), max(0, canvasSize.height - side))
        let centerX = bubbleX + side / 2.0
        let centerY = topY + side / 2.0
        // Account for two-row top toolbar height (~96pt) when positioning the floating uncaptured Prev/Next NSPanel
        let toolbarOffsetY: CGFloat = 96

        ZStack(alignment: .bottomTrailing) {
                Group {
                    if let cg = pipEngine.previewImage {
                        Image(decorative: cg, scale: 1.0)
                            .resizable()
                            .interpolation(.high)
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
                .contentShape(Rectangle())
                .highPriorityGesture(
                    DragGesture(minimumDistance: 1, coordinateSpace: .named("studioCanvas"))
                        .onChanged { value in
                            if dragStartX == nil {
                                dragStartX = bubbleX
                                dragStartY = topY
                            }
                            let startX = dragStartX ?? bubbleX
                            let startY = dragStartY ?? topY
                            let newX = min(max(accessoryWidth, startX + value.translation.width), max(accessoryWidth, canvasSize.width - side))
                            let newY = min(max(0, startY + value.translation.height), max(0, canvasSize.height - side))
                            settingsStore.settings.pipIsCustomPositioned = true
                            settingsStore.settings.pipNormalizedX = Double(newX / max(canvasSize.width, 1))
                            settingsStore.settings.pipNormalizedY = Double(newY / max(canvasSize.height, 1))
                            noteController.refreshExclusionAndFont?()
                        }
                        .onEnded { _ in
                            dragStartX = nil
                            dragStartY = nil
                        }
                )

                // Bottom-right resize handle & top-right red close button (hidden during live recording!)
                if !isRecording {
                    Circle()
                        .fill(palette.buttonBackground)
                        .overlay(Circle().stroke(palette.buttonForeground, lineWidth: 1.5))
                        .frame(width: 26, height: 26)
                        .overlay(
                            Text("⤢")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(palette.buttonForeground)
                        )
                        .contentShape(Circle())
                        .highPriorityGesture(
                            DragGesture(minimumDistance: 1, coordinateSpace: .named("studioCanvas"))
                                .onChanged { value in
                                    if resizeStartSide == nil {
                                        resizeStartSide = side
                                    }
                                    let delta = max(value.translation.width, value.translation.height)
                                    let newSide = min(520, max(110, (resizeStartSide ?? side) + delta))
                                    settingsStore.settings.pipNormalizedWidth = Double(newSide / max(canvasSize.width, 1))
                                    settingsStore.settings.pipNormalizedHeight = Double(newSide / max(canvasSize.height, 1))
                                    noteController.refreshExclusionAndFont?()
                                }
                                .onEnded { _ in
                                    resizeStartSide = nil
                                }
                        )
                }
        }
        .overlay(alignment: .topTrailing) {
            if !isRecording {
                Button {
                    settingsStore.settings.pipEnabled = false
                    pipEngine.stop() // Closing the bubble must also turn the camera off
                    onSyncPagingOverlay(false, 0, 0)
                    noteController.refreshExclusionAndFont?()
                } label: {
                    ZStack {
                        Circle()
                            .fill(Color(red: 1.0, green: 0.23, blue: 0.19))
                            .frame(width: 26, height: 26)
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(Color.white)
                    }
                }
                .buttonStyle(.plain)
                .help("Hide PiP Webcam Bubble (never captured in recording)")
            }
        }
        .frame(width: side, height: side)
        .position(x: centerX, y: centerY)
        .onAppear {
            onSyncPagingOverlay(showPagingControls, bubbleX, centerY + toolbarOffsetY)
        }
        .onChange(of: showPagingControls) { _, newVal in
            onSyncPagingOverlay(newVal, bubbleX, centerY + toolbarOffsetY)
        }
        .onChange(of: bubbleX) { _, newX in
            onSyncPagingOverlay(showPagingControls, newX, centerY + toolbarOffsetY)
        }
        .onChange(of: centerY) { _, newY in
            onSyncPagingOverlay(showPagingControls, bubbleX, newY + toolbarOffsetY)
        }
        .onDisappear {
            onSyncPagingOverlay(false, 0, 0)
        }
    }
}

/// Blogger / WordPress / Squarespace-style draggable & resizable embedded image, local video,
/// or YouTube embed that moves typed text 360° out of its way in Text Mode and layers cleanly on Slides.
private struct DraggableEmbeddedObjectView: View {
    let object: CanvasEmbeddedObject
    let scrollOffsetY: CGFloat
    let canvasSize: CGSize
    let clampVerticallyToCanvas: Bool
    let isRecording: Bool
    let image: NSImage?
    let player: AVPlayer?
    let onUpdateFrame: (CGFloat, CGFloat, CGFloat, CGFloat) -> Void
    let onUpdateRotation: (Double) -> Void
    let onUpdateTextbox: (String) -> Void
    let onUpdateTextboxBorders: ((inout CanvasTextboxBorderVisibility) -> Void) -> Void
    let onSetShapeFilled: (Bool) -> Void
    let onUpdateDrawing: (CanvasDrawingData) -> Void
    let onSetDrawingFrameVisible: (Bool) -> Void
    let onReorderLayer: (CanvasLayerOrderAction) -> Void
    let onRemove: () -> Void
    let fontFamilyRaw: String
    let fontColorHex: String
    let colorScheme: ColorScheme
    let palette: MonochromePalette

    @State private var dragStartDocX: CGFloat?
    @State private var dragStartDocY: CGFloat?
    @State private var resizeStartW: CGFloat?
    @State private var resizeStartH: CGFloat?
    @State private var rotateStartAngle: Double?
    @State private var rotateInitialDegrees: Double?
    @State private var isPlayingLocalVideo: Bool = false
    @State private var isHovered: Bool = false

    private var preservesAspectRatioOnResize: Bool {
        switch object.kind {
        case .image, .video, .youtube: return true
        case .shape, .arrow, .line, .textbox, .drawing: return false
        }
    }

    private var isFramedDrawing: Bool {
        if case .drawing(let data) = object.kind {
            return data.isFrameVisible
        }
        return false
    }

    private var isDrawingObject: Bool {
        if case .drawing = object.kind { return true }
        return false
    }

    var body: some View {
        let screenY = object.docY - scrollOffsetY
        let centerX = object.docX + object.width / 2.0
        let centerY = screenY + object.height / 2.0
        let showControls = !isRecording && (isFramedDrawing || isHovered || dragStartDocX != nil || resizeStartW != nil || rotateStartAngle != nil)

        ZStack(alignment: .bottomTrailing) {
            // Pure frameless rendering for embedded objects, except Drawing when its framed window is visible
            mediaBody
                .frame(width: object.width, height: object.height)
                .background(Color.clear)

            // Top-left hover drag handle (non-framed objects only; framed Drawing uses its header bar to drag)
            if showControls && !isFramedDrawing {
                Circle()
                    .fill(palette.buttonBackground)
                    .overlay(Circle().stroke(palette.buttonForeground, lineWidth: 1.5))
                    .frame(width: 24, height: 24)
                    .overlay(
                        Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(palette.buttonForeground)
                    )
                    .contentShape(Circle())
                    .highPriorityGesture(moveGesture)
                    .help("Drag to reposition")
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }

            // Top-center Play/Pause pill for embedded local videos (hover-only, hidden during live recording)
            if showControls, case .video = object.kind, let player {
                Button(isPlayingLocalVideo ? "Pause" : "Play") {
                    if isPlayingLocalVideo {
                        player.pause()
                    } else {
                        player.play()
                    }
                    isPlayingLocalVideo.toggle()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(palette.buttonForeground)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    Capsule()
                        .fill(palette.buttonBackground)
                        .overlay(Capsule().stroke(palette.buttonForeground, lineWidth: 1))
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }

            // Top-right delete button (non-framed objects only; framed Drawing has its own header close button)
            if showControls && !isFramedDrawing {
                Button {
                    onRemove()
                } label: {
                    ZStack {
                        Circle()
                            .fill(Color(red: 1.0, green: 0.23, blue: 0.19))
                            .frame(width: 22, height: 22)
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Color.white)
                    }
                }
                .buttonStyle(.plain)
                .help("Delete object")
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            }

            // Bottom-left 360° free-rotation handle (drag clockwise or counter-clockwise; double-click to reset to 0°)
            if showControls {
                Circle()
                    .fill(palette.buttonBackground)
                    .overlay(Circle().stroke(palette.buttonForeground, lineWidth: 1.5))
                    .frame(width: 24, height: 24)
                    .overlay(
                        Text("↻")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(palette.buttonForeground)
                    )
                    .contentShape(Circle())
                    .onTapGesture(count: 2) {
                        onUpdateRotation(0)
                    }
                    .highPriorityGesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .named("studioCanvas"))
                            .onChanged { value in
                                let objCenter = CGPoint(x: centerX, y: centerY)
                                let currentAngle = CanvasRotationMath.angleDegrees(from: objCenter, to: value.location)
                                if rotateStartAngle == nil {
                                    rotateStartAngle = currentAngle
                                    rotateInitialDegrees = object.rotationDegrees
                                }
                                let delta = currentAngle - (rotateStartAngle ?? currentAngle)
                                onUpdateRotation((rotateInitialDegrees ?? object.rotationDegrees) + delta)
                            }
                            .onEnded { _ in
                                rotateStartAngle = nil
                                rotateInitialDegrees = nil
                            }
                    )
                    .help("Drag clockwise or counter-clockwise to rotate 360° (double-click to reset)")
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            }

            // Bottom-right corner resize handle
            if showControls {
                Circle()
                    .fill(palette.buttonBackground)
                    .overlay(Circle().stroke(palette.buttonForeground, lineWidth: 1.5))
                    .frame(width: 24, height: 24)
                    .overlay(
                        Text("⤢")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(palette.buttonForeground)
                    )
                    .contentShape(Circle())
                    .highPriorityGesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .named("studioCanvas"))
                            .onChanged { value in
                                if resizeStartW == nil {
                                    resizeStartW = object.width
                                    resizeStartH = object.height
                                }
                                let baseW = resizeStartW ?? object.width
                                let baseH = resizeStartH ?? object.height
                                let nextW = min(max(baseW + value.translation.width, 140), max(200, canvasSize.width - object.docX))
                                let maxH = clampVerticallyToCanvas ? max(100, canvasSize.height - object.docY) : 720
                                let nextH: CGFloat
                                if preservesAspectRatioOnResize {
                                    let ratio = baseH / max(baseW, 1)
                                    nextH = min(max(nextW * ratio, 100), maxH)
                                } else {
                                    nextH = min(max(baseH + value.translation.height, 100), maxH)
                                }
                                onUpdateFrame(object.docX, object.docY, nextW, nextH)
                            }
                            .onEnded { _ in
                                resizeStartW = nil
                                resizeStartH = nil
                            }
                    )
            }
        }
        .frame(width: object.width, height: object.height)
        .contentShape(Rectangle())
        .contextMenu {
            objectContextMenuContent
        }
        .onHover { hovering in
            isHovered = hovering
        }
        .rotationEffect(.degrees(object.rotationDegrees))
        .position(x: centerX, y: centerY)
    }

    private var headerTitle: String {
        switch object.kind {
        case .image(let url): return "Drag Image — \(url.lastPathComponent)"
        case .video(let url): return "Drag Video — \(url.lastPathComponent)"
        case .youtube(let id, _, _): return "Drag YouTube — \(id)"
        case .textbox: return "Drag Textbox"
        case .line: return "Drag Line"
        case .arrow(let style): return "Drag \(style.displayTitle)"
        case .shape(let kind, _, _): return "Drag \(kind.displayTitle)"
        case .drawing: return "Drawing"
        }
    }

    @ViewBuilder
    private var mediaBody: some View {
        switch object.kind {
        case .image:
            if let nsImg = image {
                Image(nsImage: nsImg)
                    .resizable()
                    .interpolation(.high)
                    .antialiased(true)
                    .scaledToFit()
                    .contentShape(Rectangle())
                    .highPriorityGesture(moveGesture)
            }
        case .video:
            if let player {
                CanvasAVPlayerRepresentable(player: player)
            }
        case .youtube(let videoID, _, _):
            YouTubeEmbedWebView(videoID: videoID)
        case .textbox(let text, let borders):
            ZStack {
                AutoSizingTextboxEditor(
                    text: text,
                    boxSize: CGSize(width: object.width, height: object.height),
                    fontFamilyRaw: fontFamilyRaw,
                    fontColorHex: fontColorHex,
                    colorScheme: colorScheme,
                    isTransparentBackground: true,
                    centeredAlignment: false,
                    onTextChanged: onUpdateTextbox
                )
                .padding(6)

                // Four individually toggleable borders with 10pt right-click hit strips
                textboxBordersOverlay(borders: borders)
            }
        case .line:
            CanvasVectorLineView(color: palette.primaryText)
                .contentShape(Rectangle())
                .highPriorityGesture(moveGesture)
        case .arrow(let style):
            CanvasVectorArrowView(style: style, color: palette.primaryText)
                .contentShape(Rectangle())
                .highPriorityGesture(moveGesture)
        case .shape(let kind, let text, let isFilled):
            let bodySize = CGSize(width: object.width, height: object.height)
            let cavity = kind.textCavityRect(in: bodySize)
            ZStack(alignment: .topLeading) {
                CanvasVectorShapeView(kind: kind, color: palette.primaryText, isFilled: isFilled)
                    .contentShape(Rectangle())
                    .highPriorityGesture(moveGesture)
                    .contextMenu {
                        objectContextMenuContent
                    }

                AutoSizingTextboxEditor(
                    text: text,
                    boxSize: cavity.size,
                    fontFamilyRaw: fontFamilyRaw,
                    fontColorHex: fontColorHex,
                    colorScheme: colorScheme,
                    isTransparentBackground: true,
                    centeredAlignment: true,
                    overrideTextColor: isFilled ? palette.windowBackground : nil,
                    onTextChanged: onUpdateTextbox
                )
                .frame(width: cavity.width, height: cavity.height)
                .offset(x: cavity.origin.x, y: cavity.origin.y)
            }
        case .drawing(let drawingData):
            CanvasDrawingWindowView(
                drawingData: drawingData,
                isRecording: isRecording,
                palette: palette,
                moveGesture: moveGesture,
                onUpdateDrawing: onUpdateDrawing,
                onHideFrame: { onSetDrawingFrameVisible(false) },
                onRemove: onRemove
            )
        }
    }

    @ViewBuilder
    private var objectContextMenuContent: some View {
        switch object.kind {
        case .textbox(_, let borders):
            Button(borders.allHidden ? "Show All Borders" : "Hide All Borders") {
                onUpdateTextboxBorders { $0.toggleAllBorders() }
            }
            Button(borders.showTop ? "Hide Top Border" : "Show Top Border") {
                onUpdateTextboxBorders { $0.showTop.toggle() }
            }
            Button(borders.showBottom ? "Hide Bottom Border" : "Show Bottom Border") {
                onUpdateTextboxBorders { $0.showBottom.toggle() }
            }
            Button(borders.showLeft ? "Hide Left Border" : "Show Left Border") {
                onUpdateTextboxBorders { $0.showLeft.toggle() }
            }
            Button(borders.showRight ? "Hide Right Border" : "Show Right Border") {
                onUpdateTextboxBorders { $0.showRight.toggle() }
            }
            Divider()
        case .shape:
            Button("Fill Shape") {
                onSetShapeFilled(true)
            }
            Button("Unfill Shape") {
                onSetShapeFilled(false)
            }
            Divider()
        default:
            EmptyView()
        }

        ForEach(CanvasLayerOrderAction.allCases) { layerAction in
            Button(layerAction.displayTitle) {
                onReorderLayer(layerAction)
            }
        }

        if isDrawingObject {
            Divider()
            Button("Show Framed Window") {
                onSetDrawingFrameVisible(true)
            }
        }
    }

    private func textboxBordersOverlay(borders: CanvasTextboxBorderVisibility) -> some View {
        ZStack {
            // Top border + 10pt hit strip
            VStack(spacing: 0) {
                Rectangle()
                    .fill(borders.showTop ? palette.borderColor : Color.clear)
                    .frame(height: 2)
                Color.clear
                    .frame(height: 8)
            }
            .contentShape(Rectangle())
            .contextMenu { objectContextMenuContent }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            // Bottom border + 10pt hit strip
            VStack(spacing: 0) {
                Color.clear
                    .frame(height: 8)
                Rectangle()
                    .fill(borders.showBottom ? palette.borderColor : Color.clear)
                    .frame(height: 2)
            }
            .contentShape(Rectangle())
            .contextMenu { objectContextMenuContent }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)

            // Left border + 10pt hit strip
            HStack(spacing: 0) {
                Rectangle()
                    .fill(borders.showLeft ? palette.borderColor : Color.clear)
                    .frame(width: 2)
                Color.clear
                    .frame(width: 8)
            }
            .contentShape(Rectangle())
            .contextMenu { objectContextMenuContent }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)

            // Right border + 10pt hit strip
            HStack(spacing: 0) {
                Color.clear
                    .frame(width: 8)
                Rectangle()
                    .fill(borders.showRight ? palette.borderColor : Color.clear)
                    .frame(width: 2)
            }
            .contentShape(Rectangle())
            .contextMenu { objectContextMenuContent }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
        }
    }

    private var moveGesture: some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named("studioCanvas"))
            .onChanged { value in
                if dragStartDocX == nil {
                    dragStartDocX = object.docX
                    dragStartDocY = object.docY
                }
                let startX = dragStartDocX ?? object.docX
                let startY = dragStartDocY ?? object.docY
                let nextX = min(max(0, startX + value.translation.width), max(0, canvasSize.width - object.width))
                let rawY = max(0, startY + value.translation.height)
                let nextY = clampVerticallyToCanvas ? min(rawY, max(0, canvasSize.height - object.height)) : rawY
                onUpdateFrame(nextX, nextY, object.width, object.height)
            }
            .onEnded { _ in
                dragStartDocX = nil
                dragStartDocY = nil
            }
    }
}

private struct CanvasVectorLineView: View {
    let color: Color

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.clear
                Path { p in
                    let midY = geo.size.height / 2.0
                    p.move(to: CGPoint(x: 16, y: midY))
                    p.addLine(to: CGPoint(x: max(20, geo.size.width - 16), y: midY))
                }
                .stroke(color, style: StrokeStyle(lineWidth: 6, lineCap: .round))
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
        }
    }
}

private struct CanvasVectorArrowView: View {
    let style: CanvasArrowStyle
    let color: Color

    var body: some View {
        GeometryReader { geo in
            let midY = geo.size.height / 2.0
            let startX: CGFloat = 18
            let endX: CGFloat = max(44, geo.size.width - 18)
            let head: CGFloat = min(18, geo.size.height * 0.28)

            Path { p in
                // Shaft
                p.move(to: CGPoint(x: startX, y: midY))
                p.addLine(to: CGPoint(x: endX, y: midY))
                // Right head (always present)
                p.move(to: CGPoint(x: endX - head, y: midY - head * 0.7))
                p.addLine(to: CGPoint(x: endX, y: midY))
                p.addLine(to: CGPoint(x: endX - head, y: midY + head * 0.7))
                // Left head (Double Head Arrow)
                if style == .doubleHead {
                    p.move(to: CGPoint(x: startX + head, y: midY - head * 0.7))
                    p.addLine(to: CGPoint(x: startX, y: midY))
                    p.addLine(to: CGPoint(x: startX + head, y: midY + head * 0.7))
                }
            }
            .stroke(color, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
        }
    }
}

private struct CanvasVectorShapeView: View {
    let kind: CanvasShapeKind
    let color: Color
    let isFilled: Bool

    var body: some View {
        GeometryReader { geo in
            let insetRect = CGRect(x: 14, y: 14, width: max(20, geo.size.width - 28), height: max(20, geo.size.height - 28))
            let shapePath = path(in: insetRect)
            ZStack {
                if isFilled {
                    shapePath
                        .fill(color)
                }
                shapePath
                    .stroke(color, style: StrokeStyle(lineWidth: 5, lineJoin: .round))
            }
        }
    }

    private func path(in insetRect: CGRect) -> Path {
        switch kind {
        case .rectangle:
            return Path { p in p.addRect(insetRect) }
        case .circle:
            return Path { p in p.addEllipse(in: insetRect) }
        case .triangle:
            return Path { p in
                p.move(to: CGPoint(x: insetRect.midX, y: insetRect.minY))
                p.addLine(to: CGPoint(x: insetRect.maxX, y: insetRect.maxY))
                p.addLine(to: CGPoint(x: insetRect.minX, y: insetRect.maxY))
                p.closeSubpath()
            }
        case .diamond:
            return Path { p in
                p.move(to: CGPoint(x: insetRect.midX, y: insetRect.minY))
                p.addLine(to: CGPoint(x: insetRect.maxX, y: insetRect.midY))
                p.addLine(to: CGPoint(x: insetRect.midX, y: insetRect.maxY))
                p.addLine(to: CGPoint(x: insetRect.minX, y: insetRect.midY))
                p.closeSubpath()
            }
        }
    }
}

private struct YouTubeEmbedWebView: NSViewRepresentable {
    let videoID: String

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsAirPlayForMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.websiteDataStore = .nonPersistent() // No YouTube / Google cookies on disk
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.uiDelegate = context.coordinator
        webView.navigationDelegate = context.coordinator
        webView.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
        loadEmbed(in: webView, coordinator: context.coordinator)
        return webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {
        if context.coordinator.loadedVideoID != videoID {
            loadEmbed(in: nsView, coordinator: context.coordinator)
        }
    }

    private func loadEmbed(in webView: WKWebView, coordinator: Coordinator) {
        coordinator.loadedVideoID = videoID
        let origin = "https://crispvanelabs.com"
        let embedSrc = "https://www.youtube-nocookie.com/embed/\(videoID)?playsinline=1&rel=0&modestbranding=1&enablejsapi=1&vq=hd2160&origin=\(origin)"
        let html = """
        <!DOCTYPE html>
        <html>
        <head>
        <meta charset="utf-8">
        <meta name="referrer" content="strict-origin-when-cross-origin">
        <style>
          html, body { margin: 0; padding: 0; width: 100%; height: 100%; background: #000; overflow: hidden; }
          iframe { position: fixed; inset: 0; width: 100%; height: 100%; border: 0; }
        </style>
        </head>
        <body>
          <iframe
            src="\(embedSrc)"
            title="YouTube video player"
            frameborder="0"
            referrerpolicy="strict-origin-when-cross-origin"
            allow="accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; picture-in-picture; web-share"
            allowfullscreen>
          </iframe>
        </body>
        </html>
        """
        webView.loadHTMLString(html, baseURL: URL(string: origin))
    }

    @MainActor
    final class Coordinator: NSObject, WKUIDelegate, WKNavigationDelegate {
        var loadedVideoID: String = ""

        /// Opens target="_blank" / window.open() clicks (such as YouTube's bottom-right "YouTube" button)
        /// in the user's external default browser.
        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if let url = navigationAction.request.url,
               let scheme = url.scheme?.lowercased(),
               scheme == "https" || scheme == "http" {
                NSWorkspace.shared.open(url)
            }
            return nil
        }

        /// Opens activated external HTTP(S) links in the user's external default browser
        /// without replacing the embedded YouTube player frame.
        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
        ) {
            if navigationAction.navigationType == .linkActivated,
               let url = navigationAction.request.url,
               let scheme = url.scheme?.lowercased(),
               scheme == "https" || scheme == "http" {
                NSWorkspace.shared.open(url)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }
    }
}

/// Interactive drawing object supporting mouse cursor, trackpad, Apple Pencil, Samsung S Pen,
/// and touch pointer drawing. Opens as a framed monochrome box window with a header button
/// to hide the background and framed border, leaving only the drawing strokes.
private struct CanvasDrawingWindowView<MoveGesture: Gesture>: View {
    let drawingData: CanvasDrawingData
    let isRecording: Bool
    let palette: MonochromePalette
    let moveGesture: MoveGesture
    let onUpdateDrawing: (CanvasDrawingData) -> Void
    let onHideFrame: () -> Void
    let onRemove: () -> Void

    @State private var activeStrokePoints: [CanvasDrawingPoint] = []

    private var colorSwatches: [(label: String, hex: String)] {
        [
            ("Auto", ""),
            ("Red", "#FF3B30"),
            ("Blue", "#007AFF"),
            ("Green", "#34C759"),
            ("Yellow", "#FFCC00")
        ]
    }

    var body: some View {
        if drawingData.isFrameVisible {
            VStack(spacing: 0) {
                // Framed box window header: drag to reposition + drawing tools + Hide Frame button + close
                HStack(spacing: 6) {
                    Text("Drawing")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(palette.primaryText)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    // Compact ink colour swatches
                    HStack(spacing: 4) {
                        ForEach(colorSwatches, id: \.hex) { swatch in
                            let isSelected = drawingData.activeColorHex.caseInsensitiveCompare(swatch.hex) == .orderedSame
                            let swatchColor = resolvedColor(for: swatch.hex)
                            Button {
                                var next = drawingData
                                next.activeColorHex = swatch.hex
                                onUpdateDrawing(next)
                            } label: {
                                Circle()
                                    .fill(swatchColor)
                                    .frame(width: 12, height: 12)
                                    .overlay(
                                        Circle()
                                            .stroke(palette.borderColor, lineWidth: isSelected ? 2.0 : 0.8)
                                            .padding(-1.5)
                                    )
                            }
                            .buttonStyle(.plain)
                            .help("Ink: \(swatch.label)")
                        }
                    }

                    if !drawingData.strokes.isEmpty {
                        Button("Undo") {
                            var next = drawingData
                            _ = next.strokes.popLast()
                            onUpdateDrawing(next)
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(palette.buttonForeground)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(palette.buttonBackground))

                        Button("Clear") {
                            var next = drawingData
                            next.strokes.removeAll()
                            onUpdateDrawing(next)
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(palette.buttonForeground)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(palette.buttonBackground))
                    }

                    Button("Hide Frame") {
                        onHideFrame()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(palette.buttonForeground)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(palette.buttonBackground))
                    .help("Hide the background and framed window border, leaving only the drawing")

                    Button {
                        onRemove()
                    } label: {
                        ZStack {
                            Circle()
                                .fill(Color(red: 1.0, green: 0.23, blue: 0.19))
                                .frame(width: 18, height: 18)
                            Image(systemName: "xmark")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(Color.white)
                        }
                    }
                    .buttonStyle(.plain)
                    .help("Delete drawing")
                }
                .padding(.horizontal, 10)
                .frame(height: 32)
                .background(palette.windowBackground)
                .overlay(Rectangle().frame(height: 1).foregroundStyle(palette.borderColor), alignment: .bottom)
                .contentShape(Rectangle())
                .highPriorityGesture(moveGesture)

                // Interactive drawing pad accepting mouse, trackpad, Apple Pencil, S Pen, and touch pointer input
                drawingSurface(interactive: true)
                    .background(palette.windowBackground)
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(palette.borderColor, lineWidth: 2)
            )
        } else {
            // Frameless mode: zero background, zero header, zero border — only the drawing strokes
            drawingSurface(interactive: false)
                .background(Color.clear)
                .contentShape(Rectangle())
                .highPriorityGesture(moveGesture)
        }
    }

    private func drawingSurface(interactive: Bool) -> some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack {
                Canvas { context, canvasSize in
                    for stroke in drawingData.strokes {
                        drawStroke(
                            points: stroke.points,
                            lineWidth: stroke.lineWidth,
                            color: resolvedColor(for: stroke.colorHex),
                            in: &context,
                            size: canvasSize
                        )
                    }
                    if !activeStrokePoints.isEmpty {
                        drawStroke(
                            points: activeStrokePoints,
                            lineWidth: drawingData.activeLineWidth,
                            color: resolvedColor(for: drawingData.activeColorHex),
                            in: &context,
                            size: canvasSize
                        )
                    }
                }
            }
            .frame(width: size.width, height: size.height)
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onChanged { value in
                        guard interactive else { return }
                        let nx = value.location.x / max(size.width, 1)
                        let ny = value.location.y / max(size.height, 1)
                        let pt = CanvasDrawingPoint(x: nx, y: ny)
                        if let last = activeStrokePoints.last {
                            let dx = (pt.x - last.x) * size.width
                            let dy = (pt.y - last.y) * size.height
                            if dx * dx + dy * dy < 1.5 { return }
                        }
                        activeStrokePoints.append(pt)
                    }
                    .onEnded { value in
                        guard interactive else { return }
                        let nx = value.location.x / max(size.width, 1)
                        let ny = value.location.y / max(size.height, 1)
                        var pts = activeStrokePoints
                        let endPt = CanvasDrawingPoint(x: nx, y: ny)
                        if pts.isEmpty {
                            pts.append(endPt)
                        } else if pts.last != endPt {
                            pts.append(endPt)
                        }
                        activeStrokePoints = []
                        var next = drawingData
                        next.strokes.append(
                            CanvasDrawingStroke(
                                points: pts,
                                lineWidth: drawingData.activeLineWidth,
                                colorHex: drawingData.activeColorHex
                            )
                        )
                        onUpdateDrawing(next)
                    },
                including: interactive ? .all : .none
            )
        }
    }

    private func drawStroke(
        points: [CanvasDrawingPoint],
        lineWidth: CGFloat,
        color: Color,
        in context: inout GraphicsContext,
        size: CGSize
    ) {
        guard !points.isEmpty else { return }
        if points.count == 1 {
            let p = CGPoint(x: points[0].x * size.width, y: points[0].y * size.height)
            let dotRect = CGRect(x: p.x - lineWidth / 2, y: p.y - lineWidth / 2, width: lineWidth, height: lineWidth)
            context.fill(Path(ellipseIn: dotRect), with: .color(color))
            return
        }

        var path = Path()
        let cgPoints = points.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
        path.move(to: cgPoints[0])
        if cgPoints.count == 2 {
            path.addLine(to: cgPoints[1])
        } else {
            for i in 1..<cgPoints.count {
                let prev = cgPoints[i - 1]
                let curr = cgPoints[i]
                let mid = CGPoint(x: (prev.x + curr.x) / 2.0, y: (prev.y + curr.y) / 2.0)
                path.addQuadCurve(to: mid, control: prev)
            }
            if let last = cgPoints.last {
                path.addLine(to: last)
            }
        }
        context.stroke(
            path,
            with: .color(color),
            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)
        )
    }

    private func resolvedColor(for hex: String) -> Color {
        let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
        guard cleaned.count == 6, let val = UInt64(cleaned, radix: 16) else {
            return palette.primaryText
        }
        let r = Double((val >> 16) & 0xFF) / 255.0
        let g = Double((val >> 8) & 0xFF) / 255.0
        let b = Double(val & 0xFF) / 255.0
        return Color(red: r, green: g, blue: b)
    }
}
