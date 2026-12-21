import AppKit
import SwiftUI
import AVFoundation
import UniformTypeIdentifiers
import OrbPaneCore

@MainActor
public final class NoteCanvasController: ObservableObject {
    @Published public var currentFontSize: CGFloat = DynamicFontSizer.defaultMaxFontSize
    @Published public var hasOverflowPages: Bool = false
    @Published public var embeddedMediaCount: Int = 0
    weak var textView: NSTextView?
    weak var scrollView: NSScrollView?
    var refreshExclusionAndFont: (() -> Void)?

    public init() {}

    @MainActor
    public func focusTopLeftCursor() {
        guard let tv = textView else { return }
        tv.window?.makeFirstResponder(tv)
        if tv.string.isEmpty {
            tv.setSelectedRange(NSRange(location: 0, length: 0))
        }
    }

    @MainActor
    public func insertImageFromPanel() {
        let panel = NSOpenPanel()
        panel.title = "Insert Image into Note"
        panel.allowedContentTypes = [.image, .png, .jpeg, .heic]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url, let img = NSImage(contentsOf: url) else { return }
        insertInlineImage(img)
    }

    @MainActor
    public func insertVideoFromPanel() {
        let panel = NSOpenPanel()
        panel.title = "Insert Embedded Video into Note"
        panel.allowedContentTypes = [.mpeg4Movie, .quickTimeMovie, .movie]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { @MainActor in
            let thumbnail = await generateVideoPosterImage(url: url)
            insertInlineImage(thumbnail)
        }
    }

    @MainActor
    public func clearNote() {
        guard let tv = textView else { return }
        tv.textStorage?.setAttributedString(NSAttributedString(string: ""))
        embeddedMediaCount = 0
        refreshExclusionAndFont?()
        focusTopLeftCursor()
    }

    @MainActor
    public func pageUp() {
        scrollByPage(direction: -1)
    }

    @MainActor
    public func pageDown() {
        scrollByPage(direction: 1)
    }

    @MainActor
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
        refreshExclusionAndFont?()
    }

    @MainActor
    private func insertInlineImage(_ image: NSImage) {
        guard let tv = textView else { return }
        let maxDim: CGFloat = 340
        let scale = min(1.0, maxDim / max(image.size.width, max(image.size.height, 1)))
        let targetSize = NSSize(width: max(80, image.size.width * scale), height: max(60, image.size.height * scale))
        let resized = NSImage(size: targetSize)
        resized.lockFocus()
        image.draw(in: NSRect(origin: .zero, size: targetSize))
        resized.unlockFocus()

        let attachment = NSTextAttachment()
        attachment.image = resized
        let attrStr = NSAttributedString(attachment: attachment)

        let insertionRange = tv.selectedRange()
        tv.textStorage?.beginEditing()
        tv.textStorage?.insert(NSAttributedString(string: "\n"), at: insertionRange.location)
        tv.textStorage?.insert(attrStr, at: insertionRange.location + 1)
        tv.textStorage?.insert(NSAttributedString(string: "\n"), at: insertionRange.location + 2)
        tv.textStorage?.endEditing()

        embeddedMediaCount += 1
        refreshExclusionAndFont?()
        tv.setSelectedRange(NSRange(location: insertionRange.location + 3, length: 0))
    }

    private func generateVideoPosterImage(url: URL) async -> NSImage {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        let posterCG: CGImage? = await withCheckedContinuation { cont in
            generator.generateCGImageAsynchronously(for: .zero) { cg, _, _ in
                cont.resume(returning: cg)
            }
        }
        let size = NSSize(width: 320, height: 180)
        let img = NSImage(size: size)
        img.lockFocus()
        if let cg = posterCG {
            let nsImg = NSImage(cgImage: cg, size: size)
            nsImg.draw(in: NSRect(origin: .zero, size: size))
        } else {
            NSColor.black.setFill()
            NSRect(origin: .zero, size: size).fill()
        }
        // High-contrast play badge + filename strip
        let badgeRect = NSRect(x: size.width / 2 - 28, y: size.height / 2 - 28, width: 56, height: 56)
        NSColor.black.withAlphaComponent(0.85).setFill()
        NSBezierPath(ovalIn: badgeRect).fill()
        NSColor.white.setStroke()
        let oval = NSBezierPath(ovalIn: badgeRect)
        oval.lineWidth = 2.5
        oval.stroke()

        let playAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 26, weight: .bold),
            .foregroundColor: NSColor.white
        ]
        ("▶" as NSString).draw(at: NSPoint(x: badgeRect.midX - 9, y: badgeRect.midY - 15), withAttributes: playAttrs)

        let labelRect = NSRect(x: 0, y: 0, width: size.width, height: 26)
        NSColor.black.withAlphaComponent(0.85).setFill()
        labelRect.fill()
        let nameAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        ("Video: \(url.lastPathComponent)" as NSString).draw(at: NSPoint(x: 8, y: 6), withAttributes: nameAttrs)
        img.unlockFocus()
        return img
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
        textView.importsGraphics = true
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
        textView.delegate = context.coordinator

        scrollView.documentView = textView
        scrollView.contentView.postsBoundsChangedNotifications = true

        context.coordinator.scrollView = scrollView
        context.coordinator.textView = textView
        noteController.scrollView = scrollView
        noteController.textView = textView
        noteController.refreshExclusionAndFont = { [weak coord = context.coordinator] in
            coord?.applyExclusionAndDynamicFont(colorScheme: colorScheme)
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

        init(settingsStore: AppSettingsStore, noteController: NoteCanvasController) {
            self.settingsStore = settingsStore
            self.noteController = noteController
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
        }

        @objc func boundsDidChange(_ notification: Notification) {
            applyExclusionAndDynamicFont(colorScheme: latestColorScheme)
        }

        @objc func frameDidChange(_ notification: Notification) {
            applyExclusionAndDynamicFont(colorScheme: latestColorScheme)
        }

        public func textDidChange(_ notification: Notification) {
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
            let availableHeight = max(120, viewportSize.height - textView.textContainerInset.height * 2.0)

            func applyExclusion(includePagingAccessory: Bool) {
                if settings.pipEnabled {
                    let norm = NormalizedPiPRect(
                        x: settings.pipNormalizedX,
                        y: settings.pipNormalizedY,
                        width: settings.pipNormalizedWidth,
                        height: settings.pipNormalizedHeight
                    )
                    let exclusionRect = PiPExclusionMath.documentExclusionRect(
                        pipNormalized: norm,
                        viewportSize: viewportSize,
                        scrollOffsetY: scrollOffsetY,
                        textContainerInset: textView.textContainerInset,
                        padding: 18,
                        leftAccessoryWidth: includePagingAccessory ? 88 : 0
                    )
                    let path: NSBezierPath
                    switch settings.pipShape {
                    case .circle:
                        path = NSBezierPath(roundedRect: exclusionRect, xRadius: 16, yRadius: 16)
                    case .roundedRectangle:
                        path = NSBezierPath(rect: exclusionRect)
                    }
                    textContainer.exclusionPaths = [path]
                } else {
                    textContainer.exclusionPaths = []
                }
            }

            // First measure without paging buttons to see whether the note fits on Page 1
            applyExclusion(includePagingAccessory: false)

            let rawText = textView.string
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

            // If text overflows past 17 pt onto additional pages, expand exclusion for Prev/Next buttons
            if overflows {
                applyExclusion(includePagingAccessory: true)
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
