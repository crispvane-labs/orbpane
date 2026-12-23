import SwiftUI
import OrbPaneCore

/// Lightweight wrapping horizontal flow layout (macOS 14+ SwiftUI `Layout`) so button rows
/// wrap cleanly to the next line and never clip or get cut off at window borders.
private struct FlowWrapLayout: Layout {
    var spacing: CGFloat = 8
    var rowSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var rowHeight: CGFloat = 0
        var totalWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > 0 && currentX + size.width > maxWidth {
                currentY += rowHeight + rowSpacing
                currentX = 0
                rowHeight = 0
            }
            currentX += size.width + spacing
            totalWidth = max(totalWidth, currentX - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: min(maxWidth, totalWidth), height: currentY + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var currentX = bounds.minX
        var currentY = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > bounds.minX && currentX + size.width > bounds.maxX {
                currentY += rowHeight + rowSpacing
                currentX = bounds.minX
                rowHeight = 0
            }
            subview.place(
                at: CGPoint(x: currentX, y: currentY),
                proposal: ProposedViewSize(size)
            )
            currentX += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

public struct MainRecorderView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject public var settingsStore: AppSettingsStore
    @ObservedObject public var captureEngine: ScreenCaptureEngine
    public let onOpenSettings: () -> Void
    public let onOpenStudioCanvas: () -> Void
    public let onAppearanceChanged: (AppearanceMode) -> Void

    private let previewCursorRenderer = VirtualCursorRenderer()
    @State private var showWindowPickerPopover: Bool = false
    @State private var windowSearchQuery: String = ""

    public init(
        settingsStore: AppSettingsStore,
        captureEngine: ScreenCaptureEngine,
        onOpenSettings: @escaping () -> Void,
        onOpenStudioCanvas: @escaping () -> Void,
        onAppearanceChanged: @escaping (AppearanceMode) -> Void
    ) {
        self.settingsStore = settingsStore
        self.captureEngine = captureEngine
        self.onOpenSettings = onOpenSettings
        self.onOpenStudioCanvas = onOpenStudioCanvas
        self.onAppearanceChanged = onAppearanceChanged
    }

    public var body: some View {
        let palette = MonochromePalette.forColorScheme(colorScheme)

        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                headerSection(palette: palette)

                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 12) {
                        canvasModeSection(palette: palette)
                        captureModeSection(palette: palette)
                        pipBubbleSection(palette: palette)
                        audioAndOverlaySection(palette: palette)
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)

                    VStack(alignment: .leading, spacing: 12) {
                        resolutionSection(palette: palette)
                        virtualPointerSection(palette: palette)
                        keystrokeHUDSection(palette: palette)
                        recordingControlsSection(palette: palette)
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(palette.windowBackground)
        .foregroundStyle(palette.primaryText)
        .frame(minWidth: 1080, minHeight: 680)
        .task {
            await captureEngine.refreshSources()
            await captureEngine.syncPiPVisibility(settingsStore: settingsStore)
            captureEngine.syncKeystrokeHUDPosition(from: settingsStore.settings)
        }
    }

    private func headerSection(palette: MonochromePalette) -> some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                Text("OrbPane")
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(palette.primaryText)
                Text("Local-first macOS screen recorder — YouTube MP4 (4K / 1080p / 720p)")
                    .font(.system(size: 13))
                    .foregroundStyle(palette.secondaryText)
            }
            Spacer()
            if let remaining = captureEngine.countdownSecondsRemaining {
                MonochromeButton(
                    "Cancel Timer (\(remaining)s)",
                    isActive: false
                ) {
                    captureEngine.cancelCountdown()
                }
            } else if captureEngine.isRecording {
                MonochromeButton(
                    "Stop Recording (\(captureEngine.formattedElapsedTime))",
                    isActive: false
                ) {
                    Task { await captureEngine.stopRecording() }
                }
            } else {
                HStack(spacing: 10) {
                    if captureEngine.lastRecordedURL != nil {
                        MonochromeButton("Reveal Last Recorded File", isActive: false) {
                            captureEngine.revealLastRecordingInFinder()
                        }
                    }
                    MonochromeButton("Start Recording", isActive: false) {
                        Task { await captureEngine.startRecording(settings: settingsStore.settings) }
                    }
                }
            }
        }
    }

    private func recordingControlsSection(palette: MonochromePalette) -> some View {
        sectionBox(title: "Recording Controls & Output", palette: palette) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    MonochromeButton("Refresh Sources", isActive: false) {
                        Task { await captureEngine.refreshSources() }
                    }

                    MonochromeButton("Choose Output Folder", isActive: false) {
                        captureEngine.chooseOutputFolder()
                    }
                }

                if let folder = captureEngine.outputFolderURL {
                    Text("Output folder: \(folder.path)")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.secondaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                } else {
                    Text("Output folder: Not selected yet (will prompt when starting recording)")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.secondaryText)
                }

                Text("Status: \(captureEngine.statusMessage)")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.primaryText)

                if let err = captureEngine.errorMessage {
                    Text("Notice: \(err)")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(palette.primaryText)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(palette.borderColor, lineWidth: 1.5)
                        )
                }

                if let lastURL = captureEngine.lastRecordedURL {
                    HStack(spacing: 10) {
                        MonochromeButton("Reveal in Finder", isActive: false) {
                            captureEngine.revealLastRecordingInFinder()
                        }
                        MonochromeButton("Save As…", isActive: false) {
                            captureEngine.saveLastRecordingAs()
                        }
                        if settingsStore.settings.captionsEnabled {
                            MonochromeButton(
                                captureEngine.isGeneratingCaptions ? "Generating Captions…" : "Generate Captions",
                                isActive: captureEngine.isGeneratingCaptions
                            ) {
                                Task { await captureEngine.generateCaptionsForLastRecording(settings: settingsStore.settings) }
                            }
                        }
                        if captureEngine.lastCaptionsSRTURL != nil {
                            MonochromeButton("Reveal Captions (.srt)", isActive: false) {
                                captureEngine.revealLastCaptionsInFinder()
                            }
                        }
                        Text(lastURL.lastPathComponent)
                            .font(.system(size: 12))
                            .foregroundStyle(palette.secondaryText)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }

                if let capMsg = captureEngine.captionStatusMessage {
                    Text(capMsg)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(palette.primaryText)
                }
            }
        }
    }

    private func captureModeSection(palette: MonochromePalette) -> some View {
        sectionBox(title: "Capture Mode (Remembered Across Launches)", palette: palette) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    ForEach(CaptureMode.allCases) { mode in
                        MonochromeButton(
                            mode.displayTitle,
                            isActive: settingsStore.settings.captureMode == mode
                        ) {
                            settingsStore.settings.captureMode = mode
                            if mode == .customRegion {
                                captureEngine.openRegionSelector(settingsStore: settingsStore)
                            } else if settingsStore.settings.pipEnabled {
                                Task { await captureEngine.showPiPBubble(settingsStore: settingsStore) }
                            }
                        }
                    }
                }

                switch settingsStore.settings.captureMode {
                case .fullScreen:
                    if !captureEngine.displays.isEmpty {
                        Picker("Display:", selection: $captureEngine.selectedDisplayID) {
                            ForEach(captureEngine.displays) { display in
                                Text(display.label).tag(Optional(display.id))
                            }
                        }
                        .pickerStyle(.menu)
                        .frame(maxWidth: 360)
                    }
                case .appWindow:
                    if !captureEngine.windows.isEmpty {
                        HStack(spacing: 10) {
                            Text("App Window:")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(palette.primaryText)

                            let selectedLabel = captureEngine.windows.first(where: { $0.id == captureEngine.selectedWindowID })?.displayLabel ?? "Select App Window"
                            MonochromeButton(
                                "\(selectedLabel) ⌄",
                                isActive: showWindowPickerPopover,
                                maxWidth: 480,
                                alignment: .leading
                            ) {
                                windowSearchQuery = ""
                                showWindowPickerPopover.toggle()
                            }
                            .popover(isPresented: $showWindowPickerPopover, arrowEdge: .bottom) {
                                searchableAppWindowPopover(palette: palette)
                            }
                        }
                    } else {
                        Text("No capturable windows found yet. Click Refresh Sources after granting Screen Recording permission.")
                            .font(.system(size: 12))
                            .foregroundStyle(palette.secondaryText)
                    }
                case .customRegion:
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 12) {
                            MonochromeButton("Select Custom Region…", isActive: false) {
                                captureEngine.openRegionSelector(settingsStore: settingsStore)
                            }
                            let r = settingsStore.settings.customRegion
                            Text(String(format: "Region: %.0f%% × %.0f%% (offset %.0f%%, %.0f%%)", r.width * 100, r.height * 100, r.x * 100, r.y * 100))
                                .font(.system(size: 12))
                                .foregroundStyle(palette.secondaryText)
                        }
                        Text("Tip: Multi-display recording spans all intersected screens automatically, and turning off System Settings → Desktop & Dock → Displays have separate Spaces lets the dotted box render visually across display edges.")
                            .font(.system(size: 12))
                            .foregroundStyle(palette.secondaryText)
                    }
                }
            }
        }
    }

    private func resolutionSection(palette: MonochromePalette) -> some View {
        sectionBox(title: "YouTube Export Preset (MP4 Fast-Start Default)", palette: palette) {
            VStack(alignment: .leading, spacing: 8) {
                FlowWrapLayout(spacing: 8, rowSpacing: 8) {
                    ForEach(YouTubeResolution.allCases) { res in
                        MonochromeButton(
                            res.displayTitle,
                            isActive: settingsStore.settings.youtubeResolution == res
                        ) {
                            settingsStore.settings.youtubeResolution = res
                        }
                    }
                }
                FlowWrapLayout(spacing: 8, rowSpacing: 8) {
                    ForEach(YouTubeVideoCodec.allCases) { codec in
                        MonochromeButton(
                            codec.displayTitle,
                            isActive: settingsStore.settings.youtubeCodec == codec
                        ) {
                            settingsStore.settings.youtubeCodec = codec
                        }
                    }
                    MonochromeButton("30 fps", isActive: settingsStore.settings.youtubeFrameRate == 30) {
                        settingsStore.settings.youtubeFrameRate = 30
                    }
                    MonochromeButton("60 fps", isActive: settingsStore.settings.youtubeFrameRate == 60) {
                        settingsStore.settings.youtubeFrameRate = 60
                    }
                }
            }
        }
    }

    private func virtualPointerSection(palette: MonochromePalette) -> some View {
        sectionBox(title: "Virtual Mouse Pointer (App-Level Only — Never Changes OS Cursor)", palette: palette) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 16) {
                    // Live rendered vector cursor preview
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(palette.windowBackground)
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(palette.borderColor, lineWidth: 1)
                            )
                            .frame(width: 96, height: 96)

                        if let cg = previewCursorRenderer.cursorCGImage(
                            for: VirtualPointerStyle(
                                scale: min(settingsStore.settings.virtualPointerScale, 2.2),
                                colorHex: settingsStore.settings.virtualPointerColorHex,
                                outlineColorHex: settingsStore.settings.virtualPointerOutlineColorHex,
                                isPressed: false
                            )
                        ) {
                            Image(decorative: cg, scale: 2.0)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 72, height: 72)
                        }
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            MonochromeButton(
                                settingsStore.settings.virtualPointerEnabled ? "Virtual Pointer On" : "Virtual Pointer Off",
                                isActive: settingsStore.settings.virtualPointerEnabled
                            ) {
                                settingsStore.settings.virtualPointerEnabled.toggle()
                                captureEngine.syncVirtualPointerStyle(from: settingsStore.settings)
                            }
                            Text(String(format: "Scale: %.1fx | Color: %@", settingsStore.settings.virtualPointerScale, settingsStore.settings.virtualPointerColorHex))
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(palette.secondaryText)
                        }

                        HStack(spacing: 8) {
                            ForEach(ColorPresets.pointerScales, id: \.self) { presetScale in
                                MonochromeButton(
                                    String(format: "%.1fx", presetScale),
                                    isActive: abs(settingsStore.settings.virtualPointerScale - presetScale) < 0.05
                                ) {
                                    settingsStore.settings.virtualPointerScale = presetScale
                                    captureEngine.syncVirtualPointerStyle(from: settingsStore.settings)
                                }
                            }
                        }

                        Slider(
                            value: Binding(
                                get: { settingsStore.settings.virtualPointerScale },
                                set: { newVal in
                                    settingsStore.settings.virtualPointerScale = newVal
                                    captureEngine.syncVirtualPointerStyle(from: settingsStore.settings)
                                }
                            ),
                            in: 1.0...4.0,
                            step: 0.1
                        )
                        .frame(maxWidth: 320)
                    }
                }

                // Virtual Pointer Fill Colour
                VStack(alignment: .leading, spacing: 6) {
                    Text("Virtual Pointer Fill Colour")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(palette.primaryText)
                    FlowWrapLayout(spacing: 8, rowSpacing: 8) {
                        ForEach(ColorPresets.virtualPointer) { preset in
                            MonochromeButton(
                                preset.name,
                                isActive: settingsStore.settings.virtualPointerColorHex.caseInsensitiveCompare(preset.hex) == .orderedSame
                            ) {
                                settingsStore.settings.virtualPointerColorHex = preset.hex
                                captureEngine.syncVirtualPointerStyle(from: settingsStore.settings)
                            }
                        }
                    }
                }

                // Virtual Pointer Outline Colour
                VStack(alignment: .leading, spacing: 6) {
                    Text("Virtual Pointer Outline Colour")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(palette.primaryText)
                    FlowWrapLayout(spacing: 8, rowSpacing: 8) {
                        ForEach(ColorPresets.virtualPointerOutline) { preset in
                            MonochromeButton(
                                preset.name,
                                isActive: settingsStore.settings.virtualPointerOutlineColorHex.caseInsensitiveCompare(preset.hex) == .orderedSame
                            ) {
                                settingsStore.settings.virtualPointerOutlineColorHex = preset.hex
                                captureEngine.syncVirtualPointerStyle(from: settingsStore.settings)
                            }
                        }
                    }
                }

                // Virtual Pointer Click Ring Colour (2 cm expanding ring on left click for 2 seconds)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Virtual Pointer Click Ring Colour")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(palette.primaryText)
                    FlowWrapLayout(spacing: 8, rowSpacing: 8) {
                        ForEach(ColorPresets.virtualPointer) { preset in
                            MonochromeButton(
                                preset.name,
                                isActive: settingsStore.settings.virtualPointerClickRingColorHex.caseInsensitiveCompare(preset.hex) == .orderedSame
                            ) {
                                settingsStore.settings.virtualPointerClickRingColorHex = preset.hex
                                captureEngine.syncVirtualPointerStyle(from: settingsStore.settings)
                            }
                        }
                    }
                }
            }
        }
    }

    private func keystrokeHUDSection(palette: MonochromePalette) -> some View {
        sectionBox(title: "Keyboard Shortcut HUD (Contrasting Pop-Up — Auto-Fades After 2 Seconds)", palette: palette) {
            VStack(alignment: .leading, spacing: 8) {
                FlowWrapLayout(spacing: 8, rowSpacing: 8) {
                    MonochromeButton(
                        settingsStore.settings.keystrokeHUDEnabled ? "2s Keystroke HUD On" : "2s Keystroke HUD Off",
                        isActive: settingsStore.settings.keystrokeHUDEnabled
                    ) {
                        settingsStore.settings.keystrokeHUDEnabled.toggle()
                        captureEngine.syncKeystrokeHUDEnabled(
                            settingsStore.settings.keystrokeHUDEnabled,
                            fadeSeconds: settingsStore.settings.keystrokeHUDFadeSeconds
                        )
                    }

                    MonochromeButton("Test Shortcut Pop-Up (⌘ ⇧ 4)", isActive: false) {
                        captureEngine.syncKeystrokeHUDPosition(from: settingsStore.settings)
                        captureEngine.triggerTestKeystrokeBadge(
                            tokens: ["⌘", "⇧", "4"],
                            fadeSeconds: settingsStore.settings.keystrokeHUDFadeSeconds
                        )
                    }

                    MonochromeButton(
                        "Reposition 2s Keystroke HUD",
                        isActive: captureEngine.isRepositioningKeystrokeHUD
                    ) {
                        captureEngine.toggleRepositionKeystrokeHUD(settingsStore: settingsStore)
                    }

                    if !captureEngine.hasGlobalKeystrokeAccess {
                        MonochromeButton("Enable Global Input Monitoring", isActive: false) {
                            captureEngine.requestGlobalKeystrokeAccess()
                            captureEngine.openInputMonitoringSettings()
                        }
                    }
                }

                Text(
                    captureEngine.hasGlobalKeystrokeAccess
                        ? "Global shortcut detection active across all apps (ephemeral 2.0 s visual HUD — zero keystroke logging)."
                        : "Local OrbPane shortcuts active. To show shortcuts typed in other apps, enable OrbPane under System Settings → Privacy & Security → Input Monitoring."
                )
                .font(.system(size: 12))
                .foregroundStyle(palette.secondaryText)
            }
        }
    }

    private func pipBubbleSection(palette: MonochromePalette) -> some View {
        sectionBox(title: "Picture-in-Picture (PiP) Webcam Bubble (Resizable & Repositionable Anywhere)", palette: palette) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    MonochromeButton(
                        settingsStore.settings.pipEnabled ? "PiP Bubble On" : "PiP Bubble Off",
                        isActive: settingsStore.settings.pipEnabled
                    ) {
                        settingsStore.settings.pipEnabled.toggle()
                        Task { await captureEngine.syncPiPVisibility(settingsStore: settingsStore) }
                    }

                    MonochromeButton("Reset Bubble to Bottom-Right", isActive: false) {
                        captureEngine.resetPiPBubblePosition(settingsStore: settingsStore)
                    }
                }

                HStack(spacing: 10) {
                    ForEach(PiPShape.allCases) { shape in
                        MonochromeButton(
                            shape.displayTitle,
                            isActive: settingsStore.settings.pipShape == shape
                        ) {
                            settingsStore.settings.pipShape = shape
                            captureEngine.syncPiPConfig(from: settingsStore.settings)
                        }
                    }
                }

                FlowWrapLayout(spacing: 8, rowSpacing: 8) {
                    ForEach(PiPBackgroundMode.allCases) { bgMode in
                        MonochromeButton(
                            bgMode.displayTitle,
                            isActive: settingsStore.settings.pipBackgroundMode == bgMode
                        ) {
                            settingsStore.settings.pipBackgroundMode = bgMode
                            captureEngine.syncPiPConfig(from: settingsStore.settings)
                        }
                    }
                }

                if settingsStore.settings.pipBackgroundMode == .solidColor {
                    FlowWrapLayout(spacing: 8, rowSpacing: 8) {
                        ForEach(PiPSolidColorPresets.all) { preset in
                            MonochromeButton(
                                preset.name,
                                isActive: settingsStore.settings.pipSolidColorHex.caseInsensitiveCompare(preset.hex) == .orderedSame
                            ) {
                                settingsStore.settings.pipSolidColorHex = preset.hex
                                captureEngine.syncPiPConfig(from: settingsStore.settings)
                            }
                        }
                    }
                }

                if let camErr = captureEngine.pipEngine.cameraErrorMessage {
                    Text("Camera Notice: \(camErr)")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(palette.primaryText)
                } else {
                    Text("PiP stays bounded inside your active Custom Region, App Window, Full Screen, or Studio Canvas (auto-anchored at bottom-right unless repositioned inside the bounds). Transparent mode uses on-device Apple Vision person segmentation.")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.secondaryText)
                }
            }
        }
    }

    private func audioAndOverlaySection(palette: MonochromePalette) -> some View {
        sectionBox(title: "Audio & Overlays", palette: palette) {
            VStack(alignment: .leading, spacing: 8) {
                FlowWrapLayout(spacing: 8, rowSpacing: 8) {
                    MonochromeButton(
                        "System Audio",
                        isActive: settingsStore.settings.recordSystemAudio
                    ) {
                        settingsStore.settings.recordSystemAudio.toggle()
                    }
                    MonochromeButton(
                        "Microphone",
                        isActive: settingsStore.settings.recordMicrophone
                    ) {
                        settingsStore.settings.recordMicrophone.toggle()
                    }
                    MonochromeButton(
                        "Virtual Pointer",
                        isActive: settingsStore.settings.virtualPointerEnabled
                    ) {
                        settingsStore.settings.virtualPointerEnabled.toggle()
                        captureEngine.syncVirtualPointerStyle(from: settingsStore.settings)
                    }
                    MonochromeButton(
                        "2s Keystroke HUD",
                        isActive: settingsStore.settings.keystrokeHUDEnabled
                    ) {
                        settingsStore.settings.keystrokeHUDEnabled.toggle()
                        captureEngine.syncKeystrokeHUDEnabled(
                            settingsStore.settings.keystrokeHUDEnabled,
                            fadeSeconds: settingsStore.settings.keystrokeHUDFadeSeconds
                        )
                    }
                }

                HStack(spacing: 10) {
                    MonochromeButton(
                        "AI Captions (Configure in Settings)",
                        isActive: settingsStore.settings.captionsEnabled
                    ) {
                        onOpenSettings()
                    }
                }
            }
        }
    }

    private func canvasModeSection(palette: MonochromePalette) -> some View {
        sectionBox(title: "Studio Canvas Mode Behind PiP Bubble", palette: palette) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    MonochromeButton("Open Studio Canvas", isActive: false, action: onOpenStudioCanvas)
                }

                Text("Open Studio Canvas to switch between Text Mode (scrollable auto-scaling rich note behind the pinned PiP bubble) and Slides (Google Slides–style slide deck with images, playable videos, and YouTube embeds behind the PiP bubble).")
                    .font(.system(size: 12))
                    .foregroundStyle(palette.secondaryText)
            }
        }
    }

    private func searchableAppWindowPopover(palette: MonochromePalette) -> some View {
        let trimmed = windowSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = trimmed.isEmpty
            ? captureEngine.windows
            : captureEngine.windows.filter { win in
                win.displayLabel.localizedCaseInsensitiveContains(trimmed)
                    || win.appName.localizedCaseInsensitiveContains(trimmed)
                    || win.title.localizedCaseInsensitiveContains(trimmed)
            }

        return VStack(alignment: .leading, spacing: 10) {
            TextField("Search open app windows…", text: $windowSearchQuery)
                .textFieldStyle(.roundedBorder)

            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    if filtered.isEmpty {
                        Text("No matching app windows found.")
                            .font(.system(size: 12))
                            .foregroundStyle(palette.secondaryText)
                            .padding(.vertical, 8)
                    } else {
                        ForEach(filtered) { win in
                            let isSelected = (captureEngine.selectedWindowID == win.id)
                            MonochromeButton(
                                win.displayLabel,
                                isActive: isSelected,
                                maxWidth: .infinity,
                                alignment: .leading
                            ) {
                                captureEngine.selectedWindowID = win.id
                                showWindowPickerPopover = false
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, 4)
            }
            .frame(maxHeight: 300)
        }
        .padding(12)
        .frame(width: 540)
        .background(palette.windowBackground)
        .foregroundStyle(palette.primaryText)
    }

    private func sectionBox<Content: View>(
        title: String,
        palette: MonochromePalette,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 13.5, weight: .bold))
                .foregroundStyle(palette.primaryText)
                .fixedSize(horizontal: false, vertical: true)
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.windowBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(palette.borderColor, lineWidth: 1)
        )
    }
}
