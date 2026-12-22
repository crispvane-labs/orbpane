import AppKit
import SwiftUI
import AVFoundation
import CoreImage
import UniformTypeIdentifiers
import OrbPaneCore

@MainActor
public final class NoteCanvasController: ObservableObject {
    @Published public var currentFontSize: CGFloat = DynamicFontSizer.defaultMaxFontSize
    @Published public var hasOverflowPages: Bool = false
    @Published public var hasTextContent: Bool = false
    @Published public var scrollOffsetY: CGFloat = 0
    @Published public var embeddedObjects: [CanvasEmbeddedObject] = []
    @Published public var limitNotice: String?

    /// True when at least one character has been typed or at least one image, video, or YouTube embed exists.
    public var hasAnyNoteContent: Bool {
        hasTextContent || !embeddedObjects.isEmpty
    }

    public var embeddedImageCount: Int {
        embeddedObjects.filter { if case .image = $0.kind { return true }; return false }.count
    }

    public var embeddedVideoCount: Int {
        embeddedObjects.filter { if case .video = $0.kind { return true }; return false }.count
    }

    public var embeddedYouTubeCount: Int {
        embeddedObjects.filter { if case .youtube = $0.kind { return true }; return false }.count
    }

    public var embeddedTextboxCount: Int {
        embeddedObjects.filter { if case .textbox = $0.kind { return true }; return false }.count
    }

    public var embeddedLineCount: Int {
        embeddedObjects.filter { if case .line = $0.kind { return true }; return false }.count
    }

    public var embeddedArrowCount: Int {
        embeddedObjects.filter { if case .arrow = $0.kind { return true }; return false }.count
    }

    public var embeddedShapeCount: Int {
        embeddedObjects.filter { if case .shape = $0.kind { return true }; return false }.count
    }

    public var embeddedDrawingCount: Int {
        embeddedObjects.filter { if case .drawing = $0.kind { return true }; return false }.count
    }

    /// High-resolution Lanczos-upscaled NSImages cached by object ID
    public var highResImages: [UUID: NSImage] = [:]
    /// Live AVPlayers for embedded local videos cached by object ID
    public var videoPlayers: [UUID: AVPlayer] = [:]
    /// Security-scoped URLs retained for active embedded objects
    private var securityScopedURLs: [UUID: URL] = [:]

    /// The note itself. The text view is destroyed whenever the canvas shows Slides or closes, so it
    /// must not be the only place that holds the user's text.
    public internal(set) var noteText: String = ""

    weak var textView: NSTextView?
    weak var scrollView: NSScrollView?
    var refreshExclusionAndFont: (() -> Void)?

    public init() {}

    public func focusTopLeftCursor() {
        guard let tv = textView else { return }
        tv.window?.makeFirstResponder(tv)
        if tv.string.isEmpty {
            tv.setSelectedRange(NSRange(location: 0, length: 0))
        }
    }

    public func insertImageFromPanel() {
        guard CanvasSecurityLimits.canInsert(currentCount: embeddedImageCount) else {
            limitNotice = "Security limit reached: maximum \(CanvasSecurityLimits.maxObjectsPerFunction) embedded images allowed."
            return
        }
        let panel = NSOpenPanel()
        panel.title = "Insert Draggable High-Res Image"
        panel.allowedContentTypes = [.image]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.resolvesAliases = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard CanvasSecurityLimits.canInsert(currentCount: embeddedImageCount) else {
            limitNotice = "Security limit reached: maximum \(CanvasSecurityLimits.maxObjectsPerFunction) embedded images allowed."
            return
        }
        let didAccess = url.startAccessingSecurityScopedResource()
        guard let rawImg = NSImage(contentsOf: url) else {
            if didAccess { url.stopAccessingSecurityScopedResource() }
            return
        }

        let upscaled = Self.upscaleHighQuality(rawImg, targetLongEdge: 3840)
        let aspect = max(0.3, min(3.0, rawImg.size.width / max(rawImg.size.height, 1)))
        let width: CGFloat = 380
        let height: CGFloat = (width / aspect).rounded()

        let obj = CanvasEmbeddedObject(
            kind: .image(url),
            docX: 56 + CGFloat(embeddedObjects.count % 4) * 28,
            docY: scrollOffsetY + 120 + CGFloat(embeddedObjects.count % 4) * 24,
            width: width,
            height: height
        )
        if didAccess { securityScopedURLs[obj.id] = url }
        highResImages[obj.id] = upscaled
        embeddedObjects.append(obj)
        limitNotice = nil
        refreshExclusionAndFont?()
    }

    public func insertVideoFromPanel() {
        guard CanvasSecurityLimits.canInsert(currentCount: embeddedVideoCount) else {
            limitNotice = "Security limit reached: maximum \(CanvasSecurityLimits.maxObjectsPerFunction) embedded videos allowed."
            return
        }
        let panel = NSOpenPanel()
        panel.title = "Insert Draggable Embedded Video"
        panel.allowedContentTypes = [.movie, .video, .audiovisualContent]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.resolvesAliases = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard CanvasSecurityLimits.canInsert(currentCount: embeddedVideoCount) else {
            limitNotice = "Security limit reached: maximum \(CanvasSecurityLimits.maxObjectsPerFunction) embedded videos allowed."
            return
        }
        let didAccess = url.startAccessingSecurityScopedResource()

        let player = AVPlayer(url: url)
        let obj = CanvasEmbeddedObject(
            kind: .video(url),
            docX: 56 + CGFloat(embeddedObjects.count % 4) * 28,
            docY: scrollOffsetY + 120 + CGFloat(embeddedObjects.count % 4) * 24,
            width: 420,
            height: 236
        )
        if didAccess { securityScopedURLs[obj.id] = url }
        videoPlayers[obj.id] = player
        embeddedObjects.append(obj)
        limitNotice = nil
        refreshExclusionAndFont?()
    }

    public func insertYouTubeURL(_ rawURL: String) -> Bool {
        guard CanvasSecurityLimits.canInsert(currentCount: embeddedYouTubeCount) else {
            limitNotice = "Security limit reached: maximum \(CanvasSecurityLimits.maxObjectsPerFunction) embedded YouTube videos allowed."
            return false
        }
        guard let parsed = YouTubeURLParser.parse(rawURL) else {
            return false
        }
        let obj = CanvasEmbeddedObject(
            kind: .youtube(videoID: parsed.videoID, embedURL: parsed.embedURL, originalURL: rawURL),
            docX: 56 + CGFloat(embeddedObjects.count % 4) * 28,
            docY: scrollOffsetY + 120 + CGFloat(embeddedObjects.count % 4) * 24,
            width: 440,
            height: 248
        )
        embeddedObjects.append(obj)
        limitNotice = nil
        refreshExclusionAndFont?()
        return true
    }

    public func insertTextbox() {
        guard CanvasSecurityLimits.canInsert(currentCount: embeddedTextboxCount) else {
            limitNotice = "Security limit reached: maximum \(CanvasSecurityLimits.maxObjectsPerFunction) embedded textboxes allowed."
            return
        }
        let obj = CanvasEmbeddedObject(
            kind: .textbox(text: "", borders: .all),
            docX: 56 + CGFloat(embeddedObjects.count % 4) * 28,
            docY: scrollOffsetY + 120 + CGFloat(embeddedObjects.count % 4) * 24,
            width: 340,
            height: 180
        )
        embeddedObjects.append(obj)
        limitNotice = nil
        refreshExclusionAndFont?()
    }

    public func updateTextboxContent(id: UUID, text: String) {
        guard let idx = embeddedObjects.firstIndex(where: { $0.id == id }) else { return }
        switch embeddedObjects[idx].kind {
        case .textbox(_, let borders):
            embeddedObjects[idx].kind = .textbox(text: text, borders: borders)
        case .shape(let kind, _, let isFilled):
            embeddedObjects[idx].kind = .shape(kind: kind, text: text, isFilled: isFilled)
        default:
            break
        }
    }

    public func updateTextboxBorders(id: UUID, transform: (inout CanvasTextboxBorderVisibility) -> Void) {
        guard let idx = embeddedObjects.firstIndex(where: { $0.id == id }) else { return }
        if case .textbox(let text, var borders) = embeddedObjects[idx].kind {
            transform(&borders)
            embeddedObjects[idx].kind = .textbox(text: text, borders: borders)
        }
    }

    public func setShapeFilled(id: UUID, isFilled: Bool) {
        guard let idx = embeddedObjects.firstIndex(where: { $0.id == id }) else { return }
        if case .shape(let kind, let text, _) = embeddedObjects[idx].kind {
            embeddedObjects[idx].kind = .shape(kind: kind, text: text, isFilled: isFilled)
        }
    }

    public func insertLine() {
        guard CanvasSecurityLimits.canInsert(currentCount: embeddedLineCount) else {
            limitNotice = "Security limit reached: maximum \(CanvasSecurityLimits.maxObjectsPerFunction) embedded lines allowed."
            return
        }
        let obj = CanvasEmbeddedObject(
            kind: .line,
            docX: 56 + CGFloat(embeddedObjects.count % 4) * 28,
            docY: scrollOffsetY + 120 + CGFloat(embeddedObjects.count % 4) * 24,
            width: 320,
            height: 100
        )
        embeddedObjects.append(obj)
        limitNotice = nil
        refreshExclusionAndFont?()
    }

    public func insertArrow(style: CanvasArrowStyle) {
        guard CanvasSecurityLimits.canInsert(currentCount: embeddedArrowCount) else {
            limitNotice = "Security limit reached: maximum \(CanvasSecurityLimits.maxObjectsPerFunction) embedded arrows allowed."
            return
        }
        let obj = CanvasEmbeddedObject(
            kind: .arrow(style: style),
            docX: 56 + CGFloat(embeddedObjects.count % 4) * 28,
            docY: scrollOffsetY + 120 + CGFloat(embeddedObjects.count % 4) * 24,
            width: 320,
            height: 100
        )
        embeddedObjects.append(obj)
        limitNotice = nil
        refreshExclusionAndFont?()
    }

    public func insertShape(kind: CanvasShapeKind) {
        guard CanvasSecurityLimits.canInsert(currentCount: embeddedShapeCount) else {
            limitNotice = "Security limit reached: maximum \(CanvasSecurityLimits.maxObjectsPerFunction) embedded shapes allowed."
            return
        }
        let obj = CanvasEmbeddedObject(
            kind: .shape(kind: kind, text: "", isFilled: false),
            docX: 56 + CGFloat(embeddedObjects.count % 4) * 28,
            docY: scrollOffsetY + 120 + CGFloat(embeddedObjects.count % 4) * 24,
            width: 240,
            height: 200
        )
        embeddedObjects.append(obj)
        limitNotice = nil
        refreshExclusionAndFont?()
    }

    public func insertDrawing() {
        guard CanvasSecurityLimits.canInsert(currentCount: embeddedDrawingCount) else {
            limitNotice = "Security limit reached: maximum \(CanvasSecurityLimits.maxObjectsPerFunction) drawings allowed."
            return
        }
        let obj = CanvasEmbeddedObject(
            kind: .drawing(CanvasDrawingData()),
            docX: 56 + CGFloat(embeddedObjects.count % 4) * 28,
            docY: scrollOffsetY + 120 + CGFloat(embeddedObjects.count % 4) * 24,
            width: 440,
            height: 300
        )
        embeddedObjects.append(obj)
        limitNotice = nil
        refreshExclusionAndFont?()
    }

    public func updateDrawing(id: UUID, data: CanvasDrawingData) {
        guard let idx = embeddedObjects.firstIndex(where: { $0.id == id }) else { return }
        if case .drawing = embeddedObjects[idx].kind {
            embeddedObjects[idx].kind = .drawing(data)
        }
    }

    public func setDrawingFrameVisible(id: UUID, visible: Bool) {
        guard let idx = embeddedObjects.firstIndex(where: { $0.id == id }) else { return }
        if case .drawing(var data) = embeddedObjects[idx].kind {
            data.isFrameVisible = visible
            embeddedObjects[idx].kind = .drawing(data)
        }
    }

    public func reorderObject(id: UUID, action: CanvasLayerOrderAction) {
        embeddedObjects = CanvasLayerOrderMath.reorder(embeddedObjects, id: id, action: action)
    }

    public func updateObjectFrame(id: UUID, docX: CGFloat, docY: CGFloat, width: CGFloat, height: CGFloat) {
        guard let idx = embeddedObjects.firstIndex(where: { $0.id == id }) else { return }
        embeddedObjects[idx].docX = max(0, docX)
        embeddedObjects[idx].docY = max(0, docY)
        embeddedObjects[idx].width = min(max(width, 140), 960)
        embeddedObjects[idx].height = min(max(height, 100), 720)
        refreshExclusionAndFont?()
    }

    public func updateObjectRotation(id: UUID, degrees: Double) {
        guard let idx = embeddedObjects.firstIndex(where: { $0.id == id }) else { return }
        embeddedObjects[idx].rotationDegrees = CanvasRotationMath.normalizedDegrees(degrees)
        refreshExclusionAndFont?()
    }

    public func removeObject(id: UUID) {
        videoPlayers[id]?.pause()
        videoPlayers.removeValue(forKey: id)
        highResImages.removeValue(forKey: id)
        if let scoped = securityScopedURLs.removeValue(forKey: id) {
            scoped.stopAccessingSecurityScopedResource()
        }
        embeddedObjects.removeAll(where: { $0.id == id })
        limitNotice = nil
        refreshExclusionAndFont?()
    }

    public func pauseAllPlayback() {
        for p in videoPlayers.values { p.pause() }
    }

    public func clearNote() {
        pauseAllPlayback()
        videoPlayers.removeAll()
        highResImages.removeAll()
        for scoped in securityScopedURLs.values {
            scoped.stopAccessingSecurityScopedResource()
        }
        securityScopedURLs.removeAll()
        embeddedObjects.removeAll()
        hasTextContent = false
        noteText = ""
        limitNotice = nil
        guard let tv = textView else { return }
        tv.textStorage?.setAttributedString(NSAttributedString(string: ""))
        tv.undoManager?.removeAllActions() // Older undo steps refer to ranges that no longer exist
        refreshExclusionAndFont?()
        focusTopLeftCursor()
    }

    public func pageUp() {
        scrollByPage(direction: -1)
    }

    public func pageDown() {
        scrollByPage(direction: 1)
    }

    private func scrollByPage(direction: Int) {
        guard let scrollView, let documentView = scrollView.documentView else { return }
        let viewportHeight = scrollView.contentView.bounds.height
        let documentHeight = max(documentView.frame.height, viewportHeight)
        let currentY = scrollView.contentView.bounds.origin.y
        let overlap = max(48, currentFontSize * 1.6)

        let targetY: CGFloat
        if direction > 0 {
            targetY = NotePageScrollMath.nextPageOffsetY(
                currentOffsetY: currentY,
                viewportHeight: viewportHeight,
                documentHeight: documentHeight,
                overlapMargin: overlap
            )
        } else {
            targetY = NotePageScrollMath.previousPageOffsetY(
                currentOffsetY: currentY,
                viewportHeight: viewportHeight,
                documentHeight: documentHeight,
                overlapMargin: overlap
            )
        }

        scrollView.contentView.scroll(to: NSPoint(x: 0, y: targetY))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        scrollOffsetY = targetY
        refreshExclusionAndFont?()
    }

    /// Upscales images to highest visual quality using CoreImage Lanczos resampling.
    private static func upscaleHighQuality(_ image: NSImage, targetLongEdge: CGFloat) -> NSImage {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return image
        }
        let w = CGFloat(cgImage.width)
        let h = CGFloat(cgImage.height)
        let longEdge = max(w, h)
        guard longEdge > 0, longEdge < targetLongEdge else {
            return image
        }
        let scale = min(3.0, targetLongEdge / longEdge)
        let ciInput = CIImage(cgImage: cgImage)
        let lanczos = ciInput.applyingFilter("CILanczosScaleTransform", parameters: [
            kCIInputScaleKey: scale,
            kCIInputAspectRatioKey: 1.0
        ])
        let ciCtx = CIContext(options: [.useSoftwareRenderer: false])
        guard let outCG = ciCtx.createCGImage(lanczos, from: lanczos.extent) else {
            return image
        }
        return NSImage(cgImage: outCG, size: NSSize(width: lanczos.extent.width, height: lanczos.extent.height))
    }
}

public struct TextModeNoteEditorRepresentable: NSViewRepresentable {
    @ObservedObject public var settingsStore: AppSettingsStore
    @ObservedObject public var noteController: NoteCanvasController
    public let colorScheme: ColorScheme

    public init(
        settingsStore: AppSettingsStore,
        noteController: NoteCanvasController,
        colorScheme: ColorScheme
    ) {
        self.settingsStore = settingsStore
        self.noteController = noteController
        self.colorScheme = colorScheme
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(settingsStore: settingsStore, noteController: noteController)
    }

    public func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = false
        scrollView.drawsBackground = true
        scrollView.borderType = .noBorder

        let textView = NSTextView()
        textView.isRichText = true
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isEditable = true
        textView.isSelectable = true
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainerInset = NSSize(width: 24, height: 24)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.heightTracksTextView = false
        textView.textContainer?.containerSize = NSSize(width: 800, height: CGFloat.greatestFiniteMagnitude)
        textView.string = noteController.noteText
        textView.delegate = context.coordinator

        scrollView.documentView = textView
        scrollView.contentView.postsBoundsChangedNotifications = true

        context.coordinator.scrollView = scrollView
        context.coordinator.textView = textView
        noteController.scrollView = scrollView
        noteController.textView = textView
        noteController.refreshExclusionAndFont = { [weak coord = context.coordinator] in
            coord?.applyExclusionAndDynamicFont(colorScheme: coord?.latestColorScheme ?? colorScheme)
        }

        NotificationCenter.default.addObserver(
            context.coordinator,
            selector: #selector(Coordinator.boundsDidChange(_:)),
            name: NSView.boundsDidChangeNotification,
            object: scrollView.contentView
        )
        NotificationCenter.default.addObserver(
            context.coordinator,
            selector: #selector(Coordinator.frameDidChange(_:)),
            name: NSView.frameDidChangeNotification,
            object: scrollView
        )

        context.coordinator.latestColorScheme = colorScheme
        context.coordinator.applyAppearance(colorScheme: colorScheme)
        context.coordinator.applyExclusionAndDynamicFont(colorScheme: colorScheme)

        DispatchQueue.main.async {
            noteController.focusTopLeftCursor()
        }

        return scrollView
    }

    public func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.latestColorScheme = colorScheme
        context.coordinator.applyAppearance(colorScheme: colorScheme)
        context.coordinator.applyExclusionAndDynamicFont(colorScheme: colorScheme)
    }

    @MainActor
    public final class Coordinator: NSObject, NSTextViewDelegate {
        let settingsStore: AppSettingsStore
        let noteController: NoteCanvasController
        weak var scrollView: NSScrollView?
        weak var textView: NSTextView?
        var latestColorScheme: ColorScheme = .light
        private var isUpdatingLayout = false
        private var lastLayoutSignature = ""
        private let noteUndoManager = UndoManager()

        init(settingsStore: AppSettingsStore, noteController: NoteCanvasController) {
            self.settingsStore = settingsStore
            self.noteController = noteController
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
        }

        @objc func boundsDidChange(_ notification: Notification) {
            if let scrollView {
                let y = max(0, scrollView.contentView.bounds.origin.y)
                if abs(noteController.scrollOffsetY - y) >= 0.5 {
                    noteController.scrollOffsetY = y
                }
            }
            applyExclusionAndDynamicFont(colorScheme: latestColorScheme)
        }

        @objc func frameDidChange(_ notification: Notification) {
            applyExclusionAndDynamicFont(colorScheme: latestColorScheme)
        }

        public func undoManager(for view: NSTextView) -> UndoManager? {
            noteUndoManager
        }

        public func textDidChange(_ notification: Notification) {
            if let tv = textView {
                noteController.noteText = tv.string
                let nonEmpty = !tv.string.isEmpty
                if noteController.hasTextContent != nonEmpty {
                    noteController.hasTextContent = nonEmpty
                }
            }
            applyExclusionAndDynamicFont(colorScheme: latestColorScheme)
        }

        func applyAppearance(colorScheme: ColorScheme) {
            guard let scrollView, let textView else { return }
            let bgColor: NSColor = (colorScheme == .dark) ? .black : .white
            let cursorColor: NSColor = (colorScheme == .dark) ? .white : .black
            scrollView.backgroundColor = bgColor
            textView.backgroundColor = bgColor
            textView.insertionPointColor = cursorColor
        }

        func applyExclusionAndDynamicFont(colorScheme: ColorScheme) {
            guard !isUpdatingLayout,
                  let scrollView,
                  let textView,
                  let textContainer = textView.textContainer,
                  let layoutManager = textView.layoutManager else {
                return
            }
            isUpdatingLayout = true
            defer { isUpdatingLayout = false }

            let viewportSize = scrollView.contentView.bounds.size
            guard viewportSize.width > 100, viewportSize.height > 100 else { return }
            let scrollOffsetY = max(0, scrollView.contentView.bounds.origin.y)

            let settings = settingsStore.settings

            // This runs on every SwiftUI update, scroll and drag event, and each pass can lay out the whole
            // note up to a dozen times to find a font size. Skip passes in which no input has changed.
            let text = textView.string
            let pipSignature = settings.pipEnabled
                ? "\(Int(scrollOffsetY)),\(settings.pipNormalizedX),\(settings.pipNormalizedY),\(settings.pipNormalizedWidth),\(settings.pipNormalizedHeight),\(settings.pipIsCustomPositioned),\(settings.pipShape.rawValue)"
                : "off"
            let objectSignature = noteController.embeddedObjects.map {
                "\($0.docX),\($0.docY),\($0.width),\($0.height),\($0.rotationDegrees)"
            }.joined(separator: ";")
            let signature = "\(viewportSize)|\(pipSignature)|\(objectSignature)|\(settings.textFontFamily)|\(settings.textFontColorHex)|\(colorScheme == .dark)|\(text.utf16.count):\(text.hashValue)"
            guard signature != lastLayoutSignature else { return }
            lastLayoutSignature = signature

            let availableHeight = max(120, viewportSize.height - textView.textContainerInset.height * 2.0)

            func applyAllExclusions(includePagingAccessory: Bool) {
                var paths: [NSBezierPath] = []

                // 1. Pinned PiP webcam bubble exclusion (locked to viewport while scrolling)
                if settings.pipEnabled {
                    let norm = NormalizedPiPRect(
                        x: settings.pipNormalizedX,
                        y: settings.pipNormalizedY,
                        width: settings.pipNormalizedWidth,
                        height: settings.pipNormalizedHeight
                    )
                    let bounded = PiPGeometryMath.boundedFrame(
                        in: viewportSize,
                        normalized: norm,
                        isCustomPositioned: settings.pipIsCustomPositioned,
                        margin: 16,
                        minSide: 110
                    )
                    let leftExtra: CGFloat = includePagingAccessory ? 88 : 0
                    let pipRect = CGRect(
                        x: max(0, bounded.origin.x - leftExtra - textView.textContainerInset.width - 18),
                        y: max(0, scrollOffsetY + bounded.origin.y - textView.textContainerInset.height - 18),
                        width: bounded.width + leftExtra + 36,
                        height: bounded.height + 36
                    )
                    switch settings.pipShape {
                    case .circle:
                        paths.append(NSBezierPath(roundedRect: pipRect, xRadius: 16, yRadius: 16))
                    case .roundedRectangle:
                        paths.append(NSBezierPath(rect: pipRect))
                    }
                }

                // 2. All Blogger/Squarespace-style draggable embedded objects (360° text wrap!)
                for obj in noteController.embeddedObjects {
                    let objRect = obj.documentExclusionRect(
                        textContainerInset: textView.textContainerInset,
                        padding: 16
                    )
                    paths.append(NSBezierPath(rect: objRect))
                }

                textContainer.exclusionPaths = paths
            }

            applyAllExclusions(includePagingAccessory: false)

            let rawText = textView.string
            let hasChars = !rawText.isEmpty
            if noteController.hasTextContent != hasChars {
                noteController.hasTextContent = hasChars
            }
            let chosenFamily = NoteFontFamily(rawValue: settings.textFontFamily) ?? .systemSans
            let chosenColor = resolvedTextColor(hex: settings.textFontColorHex, colorScheme: colorScheme)

            let optimalSize = DynamicFontSizer.computeOptimalFontSize(
                textIsEmpty: rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                availableHeight: availableHeight
            ) { candidateSize in
                guard let storage = textView.textStorage else { return 0 }
                let testFont = self.makeNSFont(family: chosenFamily, size: candidateSize)
                let fullRange = NSRange(location: 0, length: storage.length)
                storage.beginEditing()
                storage.addAttribute(.font, value: testFont, range: fullRange)
                storage.endEditing()
                layoutManager.ensureLayout(for: textContainer)
                return layoutManager.usedRect(for: textContainer).height
            }

            let finalFont = makeNSFont(family: chosenFamily, size: optimalSize)
            let typingAttrs: [NSAttributedString.Key: Any] = [
                .font: finalFont,
                .foregroundColor: chosenColor
            ]
            textView.typingAttributes = typingAttrs

            var usedHeight: CGFloat = 0
            if let storage = textView.textStorage, storage.length > 0 {
                let fullRange = NSRange(location: 0, length: storage.length)
                storage.beginEditing()
                storage.addAttribute(.font, value: finalFont, range: fullRange)
                storage.addAttribute(.foregroundColor, value: chosenColor, range: fullRange)
                storage.endEditing()
                layoutManager.ensureLayout(for: textContainer)
                usedHeight = layoutManager.usedRect(for: textContainer).height
            }

            let overflows = DynamicFontSizer.doesOverflowSinglePage(
                fontSize: optimalSize,
                usedHeight: usedHeight,
                availableHeight: availableHeight
            )

            if overflows {
                applyAllExclusions(includePagingAccessory: true)
                layoutManager.ensureLayout(for: textContainer)
            }

            if noteController.hasOverflowPages != overflows {
                noteController.hasOverflowPages = overflows
            }
            if abs(noteController.currentFontSize - optimalSize) >= 0.5 {
                noteController.currentFontSize = optimalSize
            }
        }

        private func makeNSFont(family: NoteFontFamily, size: CGFloat) -> NSFont {
            switch family {
            case .systemSans:
                return NSFont.systemFont(ofSize: size, weight: .semibold)
            case .serif:
                return NSFont(name: "Georgia", size: size) ?? NSFont.systemFont(ofSize: size, weight: .regular)
            case .monospace:
                return NSFont.monospacedSystemFont(ofSize: size, weight: .medium)
            case .rounded:
                let base = NSFont.systemFont(ofSize: size, weight: .semibold)
                if let desc = base.fontDescriptor.withDesign(.rounded), let f = NSFont(descriptor: desc, size: size) {
                    return f
                }
                return base
            case .avenirNext:
                return NSFont(name: "Avenir Next Demi Bold", size: size) ?? NSFont.systemFont(ofSize: size, weight: .semibold)
            }
        }

        private func resolvedTextColor(hex: String, colorScheme: ColorScheme) -> NSColor {
            if hex.uppercased() == NoteFontColorPresets.autoContrastToken {
                return colorScheme == .dark ? .white : .black
            }
            if let rgba = RGBAColor(hex: hex) {
                return NSColor(red: rgba.r, green: rgba.g, blue: rgba.b, alpha: 1.0)
            }
            return colorScheme == .dark ? .white : .black
        }
    }
}

/// Non-scrolling, slide-bounded rich text editor for Studio Canvas Slides mode.
/// - Auto-scales from largest fitting font down to 17 pt minimum.
/// - Wraps 360° around the pinned PiP webcam bubble and all embedded slide objects.
/// - Strictly rejects extra typing when full at 17 pt (no scrollbar, no overflow, never shrinks below 17 pt).
public struct SlideTextEditorRepresentable: NSViewRepresentable {
    @ObservedObject public var settingsStore: AppSettingsStore
    @ObservedObject public var mediaController: MediaBackdropController
    public let stageSize: CGSize
    public let fullCanvasSize: CGSize
    public let sidebarWidth: CGFloat
    public let colorScheme: ColorScheme

    public init(
        settingsStore: AppSettingsStore,
        mediaController: MediaBackdropController,
        stageSize: CGSize,
        fullCanvasSize: CGSize,
        sidebarWidth: CGFloat,
        colorScheme: ColorScheme
    ) {
        self.settingsStore = settingsStore
        self.mediaController = mediaController
        self.stageSize = stageSize
        self.fullCanvasSize = fullCanvasSize
        self.sidebarWidth = sidebarWidth
        self.colorScheme = colorScheme
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(settingsStore: settingsStore, mediaController: mediaController)
    }

    public func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.backgroundColor = .clear
        scrollView.borderType = .noBorder

        let textView = NSTextView()
        textView.drawsBackground = false
        textView.backgroundColor = .clear
        textView.isRichText = true
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isEditable = true
        textView.isSelectable = true
        textView.isVerticallyResizable = false
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width, .height]
        textView.textContainerInset = NSSize(width: 24, height: 24)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.heightTracksTextView = false
        textView.textContainer?.containerSize = NSSize(
            width: max(200, stageSize.width - 48),
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.delegate = context.coordinator

        scrollView.documentView = textView
        context.coordinator.scrollView = scrollView
        context.coordinator.textView = textView
        context.coordinator.syncFromCurrentSlide(
            stageSize: stageSize,
            fullCanvasSize: fullCanvasSize,
            sidebarWidth: sidebarWidth,
            colorScheme: colorScheme
        )
        return scrollView
    }

    public func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.syncFromCurrentSlide(
            stageSize: stageSize,
            fullCanvasSize: fullCanvasSize,
            sidebarWidth: sidebarWidth,
            colorScheme: colorScheme
        )
    }

    @MainActor
    public final class Coordinator: NSObject, NSTextViewDelegate {
        let settingsStore: AppSettingsStore
        let mediaController: MediaBackdropController
        weak var scrollView: NSScrollView?
        weak var textView: NSTextView?
        private var activeSlideID: UUID?
        private var latestStageSize: CGSize = .zero
        private var latestFullCanvasSize: CGSize = .zero
        private var latestSidebarWidth: CGFloat = 156
        private var latestColorScheme: ColorScheme = .dark
        private var lastLayoutSignature: String = ""
        private var isUpdatingLayout = false
        private let slideUndoManager = UndoManager()

        init(settingsStore: AppSettingsStore, mediaController: MediaBackdropController) {
            self.settingsStore = settingsStore
            self.mediaController = mediaController
        }

        func syncFromCurrentSlide(
            stageSize: CGSize,
            fullCanvasSize: CGSize,
            sidebarWidth: CGFloat,
            colorScheme: ColorScheme
        ) {
            latestStageSize = stageSize
            latestFullCanvasSize = fullCanvasSize
            latestSidebarWidth = sidebarWidth
            latestColorScheme = colorScheme

            guard let textView else { return }
            let slide = mediaController.currentSlide
            if activeSlideID != slide.id {
                activeSlideID = slide.id
                if textView.string != slide.text {
                    textView.string = slide.text
                }
                slideUndoManager.removeAllActions() // Undo steps of another slide must not run on this text
                lastLayoutSignature = ""
            } else if slide.text.isEmpty && !textView.string.isEmpty {
                textView.string = ""
                slideUndoManager.removeAllActions()
                lastLayoutSignature = ""
            }

            let settings = settingsStore.settings
            let objectsSig = slide.embeddedObjects.map { obj in
                "\(obj.id.uuidString):\(Int(obj.docX)),\(Int(obj.docY)),\(Int(obj.width))x\(Int(obj.height))@\(Int(obj.rotationDegrees))"
            }.joined(separator: ";")
            let sig = "\(slide.id.uuidString)|\(Int(stageSize.width))x\(Int(stageSize.height))|\(objectsSig)|\(settings.pipEnabled)|\(Int(settings.pipNormalizedX * 100))|\(Int(settings.pipNormalizedY * 100))|\(Int(settings.pipNormalizedWidth * 100))|\(Int(settings.pipNormalizedHeight * 100))|\(settings.pipIsCustomPositioned)|\(settings.pipShape.rawValue)|\(settings.textFontFamily)|\(settings.textFontColorHex)|\(colorScheme == .dark)"
            if sig == lastLayoutSignature {
                return
            }
            lastLayoutSignature = sig

            let targetFrame = NSRect(origin: .zero, size: stageSize)
            if textView.frame.size != targetFrame.size {
                textView.frame = targetFrame
            }
            textView.insertionPointColor = (colorScheme == .dark) ? .white : .black
            applySlideLayout()
        }

        public func undoManager(for view: NSTextView) -> UndoManager? {
            slideUndoManager
        }

        public func textView(
            _ textView: NSTextView,
            shouldChangeTextIn affectedCharRange: NSRange,
            replacementString: String?
        ) -> Bool {
            guard let replacement = replacementString else { return true }
            // Always allow deletions / shortening
            if replacement.isEmpty { return true }

            let current = textView.string as NSString
            guard affectedCharRange.location <= current.length,
                  affectedCharRange.location + affectedCharRange.length <= current.length else {
                return false
            }
            let proposed = current.replacingCharacters(in: affectedCharRange, with: replacement)
            return doesTextFitAtMinFont(proposed, in: textView)
        }

        public func textDidChange(_ notification: Notification) {
            guard let textView else { return }
            mediaController.updateCurrentSlideText(textView.string)
            applySlideLayout()
        }

        private func buildExclusionPaths(for textView: NSTextView) -> [NSBezierPath] {
            var paths: [NSBezierPath] = []
            let settings = settingsStore.settings

            // 1. Pinned PiP webcam bubble (converted from full canvas coords into slide stage coords)
            if settings.pipEnabled, latestFullCanvasSize.width > 100, latestFullCanvasSize.height > 100 {
                let norm = NormalizedPiPRect(
                    x: settings.pipNormalizedX,
                    y: settings.pipNormalizedY,
                    width: settings.pipNormalizedWidth,
                    height: settings.pipNormalizedHeight
                )
                let bounded = PiPGeometryMath.boundedFrame(
                    in: latestFullCanvasSize,
                    normalized: norm,
                    isCustomPositioned: settings.pipIsCustomPositioned,
                    margin: 16,
                    minSide: 110
                )
                let localX = bounded.origin.x - latestSidebarWidth
                let pipRect = CGRect(
                    x: max(0, localX - textView.textContainerInset.width - 18),
                    y: max(0, bounded.origin.y - textView.textContainerInset.height - 18),
                    width: bounded.width + 36,
                    height: bounded.height + 36
                )
                if pipRect.maxX > 0 && pipRect.minX < latestStageSize.width {
                    switch settings.pipShape {
                    case .circle:
                        paths.append(NSBezierPath(roundedRect: pipRect, xRadius: 16, yRadius: 16))
                    case .roundedRectangle:
                        paths.append(NSBezierPath(rect: pipRect))
                    }
                }
            }

            // 2. All embedded objects on the current slide (images, local videos, YouTube)
            for obj in mediaController.currentSlideEmbeddedObjects {
                let objRect = obj.documentExclusionRect(
                    textContainerInset: textView.textContainerInset,
                    padding: 16
                )
                paths.append(NSBezierPath(rect: objRect))
            }
            return paths
        }

        private func doesTextFitAtMinFont(_ candidateText: String, in textView: NSTextView) -> Bool {
            let availableHeight = max(80, latestStageSize.height - textView.textContainerInset.height * 2.0)
            let containerWidth = max(120, latestStageSize.width - textView.textContainerInset.width * 2.0)

            let testStorage = NSTextStorage(string: candidateText)
            let chosenFamily = NoteFontFamily(rawValue: settingsStore.settings.textFontFamily) ?? .systemSans
            let minFont = makeNSFont(family: chosenFamily, size: DynamicFontSizer.defaultMinFontSize)
            testStorage.addAttribute(.font, value: minFont, range: NSRange(location: 0, length: testStorage.length))

            let testLayout = NSLayoutManager()
            let testContainer = NSTextContainer(containerSize: NSSize(width: containerWidth, height: CGFloat.greatestFiniteMagnitude))
            testContainer.lineFragmentPadding = textView.textContainer?.lineFragmentPadding ?? 5
            testContainer.exclusionPaths = buildExclusionPaths(for: textView)
            testLayout.addTextContainer(testContainer)
            testStorage.addLayoutManager(testLayout)
            testLayout.ensureLayout(for: testContainer)

            let usedHeight = testLayout.usedRect(for: testContainer).height
            return usedHeight <= availableHeight + 0.5
        }

        private func applySlideLayout() {
            guard !isUpdatingLayout,
                  let textView,
                  let textContainer = textView.textContainer,
                  let layoutManager = textView.layoutManager else {
                return
            }
            guard latestStageSize.width > 100, latestStageSize.height > 100 else { return }
            isUpdatingLayout = true
            defer { isUpdatingLayout = false }

            let availableHeight = max(80, latestStageSize.height - textView.textContainerInset.height * 2.0)
            textContainer.containerSize = NSSize(
                width: max(120, latestStageSize.width - textView.textContainerInset.width * 2.0),
                height: CGFloat.greatestFiniteMagnitude
            )
            textContainer.exclusionPaths = buildExclusionPaths(for: textView)

            let rawText = textView.string
            let chosenFamily = NoteFontFamily(rawValue: settingsStore.settings.textFontFamily) ?? .systemSans
            let chosenColor = resolvedTextColor(hex: settingsStore.settings.textFontColorHex, colorScheme: latestColorScheme)

            let optimalSize = DynamicFontSizer.computeOptimalFontSize(
                textIsEmpty: rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                availableHeight: availableHeight
            ) { candidateSize in
                guard let storage = textView.textStorage else { return 0 }
                let testFont = self.makeNSFont(family: chosenFamily, size: candidateSize)
                let fullRange = NSRange(location: 0, length: storage.length)
                storage.beginEditing()
                storage.addAttribute(.font, value: testFont, range: fullRange)
                storage.endEditing()
                layoutManager.ensureLayout(for: textContainer)
                return layoutManager.usedRect(for: textContainer).height
            }

            let finalFont = makeNSFont(family: chosenFamily, size: max(DynamicFontSizer.defaultMinFontSize, optimalSize))
            textView.typingAttributes = [
                .font: finalFont,
                .foregroundColor: chosenColor
            ]
            if let storage = textView.textStorage, storage.length > 0 {
                let fullRange = NSRange(location: 0, length: storage.length)
                storage.beginEditing()
                storage.addAttribute(.font, value: finalFont, range: fullRange)
                storage.addAttribute(.foregroundColor, value: chosenColor, range: fullRange)
                storage.endEditing()
                layoutManager.ensureLayout(for: textContainer)
            }
        }

        private func makeNSFont(family: NoteFontFamily, size: CGFloat) -> NSFont {
            switch family {
            case .systemSans:
                return NSFont.systemFont(ofSize: size, weight: .semibold)
            case .serif:
                return NSFont(name: "Georgia", size: size) ?? NSFont.systemFont(ofSize: size, weight: .regular)
            case .monospace:
                return NSFont.monospacedSystemFont(ofSize: size, weight: .medium)
            case .rounded:
                let base = NSFont.systemFont(ofSize: size, weight: .semibold)
                if let desc = base.fontDescriptor.withDesign(.rounded), let f = NSFont(descriptor: desc, size: size) {
                    return f
                }
                return base
            case .avenirNext:
                return NSFont(name: "Avenir Next Demi Bold", size: size) ?? NSFont.systemFont(ofSize: size, weight: .semibold)
            }
        }

        private func resolvedTextColor(hex: String, colorScheme: ColorScheme) -> NSColor {
            if hex.uppercased() == NoteFontColorPresets.autoContrastToken {
                return colorScheme == .dark ? .white : .black
            }
            if let rgba = RGBAColor(hex: hex) {
                return NSColor(red: rgba.r, green: rgba.g, blue: rgba.b, alpha: 1.0)
            }
            return colorScheme == .dark ? .white : .black
        }
    }
}

/// Pure-SwiftUI auto-sizing embedded Textbox / Shape interior text editor:
/// - Zero NSTextView / NSTextStorage / NSLayoutManager mutation (100% immune to macOS beachball hangs,
///   even inside 360-degree rotated shapes and 30 fps live PiP updates).
/// - Dynamically scales text to the largest fitting font size inside `boxSize` (minimum 17 pt).
public struct AutoSizingTextboxEditor: View {
    public let text: String
    public let boxSize: CGSize
    public let fontFamilyRaw: String
    public let fontColorHex: String
    public let colorScheme: ColorScheme
    public let isTransparentBackground: Bool
    public let centeredAlignment: Bool
    public let overrideTextColor: Color?
    public let onTextChanged: (String) -> Void

    @State private var draftText: String

    public init(
        text: String,
        boxSize: CGSize,
        fontFamilyRaw: String,
        fontColorHex: String,
        colorScheme: ColorScheme,
        isTransparentBackground: Bool = false,
        centeredAlignment: Bool = false,
        overrideTextColor: Color? = nil,
        onTextChanged: @escaping (String) -> Void
    ) {
        self.text = text
        self.boxSize = boxSize
        self.fontFamilyRaw = fontFamilyRaw
        self.fontColorHex = fontColorHex
        self.colorScheme = colorScheme
        self.isTransparentBackground = isTransparentBackground
        self.centeredAlignment = centeredAlignment
        self.overrideTextColor = overrideTextColor
        self.onTextChanged = onTextChanged
        self._draftText = State(initialValue: text)
    }

    public var body: some View {
        let fontSize = computeFittingFontSize(for: draftText)
        let swiftUIFont = makeSwiftUIFont(familyRaw: fontFamilyRaw, size: fontSize)
        let textColor = overrideTextColor ?? resolvedSwiftUIColor(hex: fontColorHex, colorScheme: colorScheme)
        let bgColor: Color = isTransparentBackground ? .clear : (colorScheme == .dark ? .black : .white)

        TextEditor(
            text: Binding(
                get: { draftText },
                set: { newVal in
                    draftText = newVal
                    onTextChanged(newVal)
                }
            )
        )
        .font(swiftUIFont)
        .foregroundStyle(textColor)
        .multilineTextAlignment(centeredAlignment ? .center : .leading)
        .scrollContentBackground(.hidden)
        .padding(isTransparentBackground ? 4 : 8)
        .background(bgColor)
        .onChange(of: text) { _, incoming in
            if incoming != draftText {
                draftText = incoming
            }
        }
    }

    private func computeFittingFontSize(for rawText: String) -> CGFloat {
        let pad: CGFloat = isTransparentBackground ? 8 : 16
        let availableW = max(24, boxSize.width - pad * 2.0)
        let availableH = max(24, boxSize.height - pad * 2.0)
        let maxAllowedFont = max(
            DynamicFontSizer.defaultMinFontSize,
            min(DynamicFontSizer.defaultMaxFontSize, availableH * 0.72)
        )
        let family = NoteFontFamily(rawValue: fontFamilyRaw) ?? .systemSans

        let optimal = DynamicFontSizer.computeOptimalFontSize(
            textIsEmpty: rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            availableHeight: availableH,
            minFontSize: DynamicFontSizer.defaultMinFontSize,
            maxFontSize: maxAllowedFont
        ) { candidateSize in
            let testFont = makeNSFont(family: family, size: candidateSize)
            let rect = (rawText as NSString).boundingRect(
                with: NSSize(width: max(16, availableW - 8), height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: testFont]
            )
            return ceil(rect.height)
        }
        return max(DynamicFontSizer.defaultMinFontSize, optimal)
    }

    private func makeSwiftUIFont(familyRaw: String, size: CGFloat) -> Font {
        let family = NoteFontFamily(rawValue: familyRaw) ?? .systemSans
        switch family {
        case .systemSans: return .system(size: size, weight: .semibold)
        case .serif: return .custom("Georgia", size: size)
        case .monospace: return .system(size: size, weight: .medium, design: .monospaced)
        case .rounded: return .system(size: size, weight: .semibold, design: .rounded)
        case .avenirNext: return .custom("Avenir Next Demi Bold", size: size)
        }
    }

    private func makeNSFont(family: NoteFontFamily, size: CGFloat) -> NSFont {
        switch family {
        case .systemSans: return NSFont.systemFont(ofSize: size, weight: .semibold)
        case .serif: return NSFont(name: "Georgia", size: size) ?? NSFont.systemFont(ofSize: size, weight: .regular)
        case .monospace: return NSFont.monospacedSystemFont(ofSize: size, weight: .medium)
        case .rounded:
            let base = NSFont.systemFont(ofSize: size, weight: .semibold)
            if let desc = base.fontDescriptor.withDesign(.rounded), let f = NSFont(descriptor: desc, size: size) { return f }
            return base
        case .avenirNext: return NSFont(name: "Avenir Next Demi Bold", size: size) ?? NSFont.systemFont(ofSize: size, weight: .semibold)
        }
    }

    private func resolvedSwiftUIColor(hex: String, colorScheme: ColorScheme) -> Color {
        if hex.uppercased() == NoteFontColorPresets.autoContrastToken {
            return colorScheme == .dark ? .white : .black
        }
        if let rgba = RGBAColor(hex: hex) {
            return Color(red: rgba.r, green: rgba.g, blue: rgba.b)
        }
        return colorScheme == .dark ? .white : .black
    }
}
