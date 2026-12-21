import AppKit
import SwiftUI
import AVKit
import WebKit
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
    @ObservedObject var pipEngine: WebcamPiPEngine
    @ObservedObject var noteController: NoteCanvasController
    @ObservedObject var mediaController: MediaBackdropController
    let getWindowID: () -> CGWindowID?
    let onOpenSettings: () -> Void

    @State private var showYouTubePicker: Bool = false
    @State private var youtubeQueryInput: String = ""
    @State private var youtubeSearchResults: [YouTubeSearchResult] = []
    @State private var isSearchingYouTube: Bool = false
    @State private var youtubeError: String?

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
                    MonochromeButton("Insert YouTube…", isActive: showYouTubePicker) {
                        settingsStore.settings.canvasMode = .textMode
                        youtubeError = nil
                        showYouTubePicker.toggle()
                    }
                    MonochromeButton("Clear Note", isActive: false) {
                        noteController.clearNote()
                    }
                }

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

            if showYouTubePicker {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        TextField("Paste YouTube URL or type keywords to search YouTube…", text: $youtubeQueryInput)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit {
                                runYouTubeSearchOrInsert()
                            }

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
                                            _ = noteController.insertYouTubeURL(item.watchURL)
                                            showYouTubePicker = false
                                            youtubeSearchResults = []
                                            youtubeQueryInput = ""
                                            youtubeError = nil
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

            // Main Canvas Viewport: Text Mode + Draggable Embedded Objects OR Media Backdrop, under Live Pinned PiP Bubble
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

                        // Blogger/Squarespace-style draggable & resizable embedded objects (360° text wrap)
                        ForEach(noteController.embeddedObjects) { obj in
                            DraggableEmbeddedObjectView(
                                object: obj,
                                scrollOffsetY: noteController.scrollOffsetY,
                                canvasSize: geo.size,
                                noteController: noteController,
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
                            palette: palette
                        )
                    }
                }
                .coordinateSpace(name: "studioCanvas")
                .clipped()
            }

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
            if settingsStore.settings.pipEnabled && !pipEngine.isRunning {
                pipEngine.syncConfig(from: settingsStore.settings)
                await pipEngine.start()
            }
        }
    }

    private func runYouTubeSearchOrInsert() {
        let trimmed = youtubeQueryInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            youtubeError = "Paste a YouTube link or enter keywords to search."
            return
        }
        // Direct YouTube link -> embed immediately
        if noteController.insertYouTubeURL(trimmed) {
            youtubeQueryInput = ""
            youtubeSearchResults = []
            youtubeError = nil
            showYouTubePicker = false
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
    private func mediaBackdropLayer(size: CGSize, palette: MonochromePalette) -> some View {
        ZStack {
            palette.windowBackground

            switch mediaController.mediaKind {
            case .image:
                if let img = mediaController.loadedImage {
                    Image(nsImage: img)
                        .resizable()
                        .interpolation(.high)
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
}

/// Dedicated live-observing PiP bubble overlay inside Studio Canvas so 30 fps webcam frames,
/// free repositioning anywhere on the canvas, and corner resizing work smoothly in real time.
private struct LiveDraggablePiPBubbleView: View {
    let canvasSize: CGSize
    let isRecording: Bool
    @ObservedObject var settingsStore: AppSettingsStore
    @ObservedObject var pipEngine: WebcamPiPEngine
    @ObservedObject var noteController: NoteCanvasController
    let palette: MonochromePalette

    @State private var dragStartX: CGFloat?
    @State private var dragStartY: CGFloat?
    @State private var resizeStartSide: CGFloat?

    var body: some View {
        let showPagingControls = (settingsStore.settings.canvasMode == .textMode) && noteController.hasOverflowPages
        let accessoryWidth: CGFloat = showPagingControls ? 84 : 0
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
        let totalWidth = side + accessoryWidth
        let bubbleX = min(max(accessoryWidth, bounded.origin.x), max(accessoryWidth, canvasSize.width - side))
        let groupLeftX = max(0, bubbleX - accessoryWidth)
        let topY = min(max(0, bounded.origin.y), max(0, canvasSize.height - side))

        let centerX = groupLeftX + totalWidth / 2.0
        let centerY = topY + side / 2.0

        HStack(alignment: .center, spacing: 8) {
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
        }
        .frame(width: totalWidth, height: side)
        .position(x: centerX, y: centerY)
    }
}

/// Blogger / WordPress / Squarespace-style draggable & resizable embedded image, local video,
/// or YouTube embed that moves typed text 360° out of its way in real time.
private struct DraggableEmbeddedObjectView: View {
    let object: CanvasEmbeddedObject
    let scrollOffsetY: CGFloat
    let canvasSize: CGSize
    @ObservedObject var noteController: NoteCanvasController
    let palette: MonochromePalette

    @State private var dragStartDocX: CGFloat?
    @State private var dragStartDocY: CGFloat?
    @State private var resizeStartW: CGFloat?
    @State private var resizeStartH: CGFloat?
    @State private var isPlayingLocalVideo: Bool = false

    var body: some View {
        let screenY = object.docY - scrollOffsetY
        let centerX = object.docX + object.width / 2.0
        let centerY = screenY + object.height / 2.0

        ZStack(alignment: .bottomTrailing) {
            VStack(spacing: 0) {
                // Crisp drag handle bar (click & hold anywhere on bar or image to move!)
                HStack(spacing: 6) {
                    Text(headerTitle)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(palette.buttonForeground)
                        .lineLimit(1)
                    Spacer()
                    if case .video = object.kind, let player = noteController.videoPlayers[object.id] {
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
                    }
                    Button("×") {
                        noteController.removeObject(id: object.id)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(palette.buttonForeground)
                }
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background(palette.buttonBackground)
                .contentShape(Rectangle())
                .highPriorityGesture(moveGesture)

                // Media content upscaled to highest possible quality
                mediaBody
                    .frame(width: object.width, height: max(60, object.height - 24))
                    .clipped()
            }
            .frame(width: object.width, height: object.height)
            .background(palette.windowBackground)
            .overlay(Rectangle().stroke(palette.borderColor, lineWidth: 1.5))

            // Corner resize handle (upscales smoothly while keeping aspect ratio)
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
                            let ratio = baseH / max(baseW, 1)
                            let nextW = min(max(baseW + value.translation.width, 160), max(200, canvasSize.width - 40))
                            let nextH = min(max(nextW * ratio, 110), 720)
                            noteController.updateObjectFrame(
                                id: object.id,
                                docX: object.docX,
                                docY: object.docY,
                                width: nextW,
                                height: nextH
                            )
                        }
                        .onEnded { _ in
                            resizeStartW = nil
                            resizeStartH = nil
                        }
                )
        }
        .frame(width: object.width, height: object.height)
        .position(x: centerX, y: centerY)
    }

    private var headerTitle: String {
        switch object.kind {
        case .image(let url): return "Drag Image — \(url.lastPathComponent)"
        case .video(let url): return "Drag Video — \(url.lastPathComponent)"
        case .youtube(let id, _, _): return "Drag YouTube — \(id)"
        }
    }

    @ViewBuilder
    private var mediaBody: some View {
        switch object.kind {
        case .image:
            if let nsImg = noteController.highResImages[object.id] {
                Image(nsImage: nsImg)
                    .resizable()
                    .interpolation(.high)
                    .antialiased(true)
                    .scaledToFit()
                    .contentShape(Rectangle())
                    .highPriorityGesture(moveGesture)
            }
        case .video:
            if let player = noteController.videoPlayers[object.id] {
                CanvasAVPlayerRepresentable(player: player)
            }
        case .youtube(let videoID, _, _):
            YouTubeEmbedWebView(videoID: videoID)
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
                let nextY = max(0, startY + value.translation.height)
                noteController.updateObjectFrame(
                    id: object.id,
                    docX: nextX,
                    docY: nextY,
                    width: object.width,
                    height: object.height
                )
            }
            .onEnded { _ in
                dragStartDocX = nil
                dragStartDocY = nil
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
        let webView = WKWebView(frame: .zero, configuration: config)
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
        let embedSrc = "https://www.youtube.com/embed/\(videoID)?playsinline=1&rel=0&modestbranding=1&enablejsapi=1&origin=\(origin)"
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

    final class Coordinator {
        var loadedVideoID: String = ""
    }
}
