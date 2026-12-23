import AppKit
import SwiftUI
import OrbPaneCore

/// Custom borderless floating panel that stays draggable & resizable across all connected displays
/// without AppKit clamping it to a single screen's bounds.
private final class DraggablePiPPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

/// Ensures the very first click-and-drag on an inactive floating PiP panel immediately
/// delivers mouse events to SwiftUI gestures instead of requiring a second click.
private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Live floating, draggable, resizable Picture-in-Picture webcam bubble window for
/// Full Screen and App Window modes. Can be dragged freely across the current screen
/// or any other connected display, and is excluded from raw SCStream capture so UI
/// chrome (red close X, resize handle) is never captured into the recorded video.
@MainActor
public final class PiPBubbleWindowController: NSObject, NSWindowDelegate {
    private var panel: NSPanel?
    private var onGeometryChanged: ((NormalizedPiPRect, UInt32?) -> Void)?
    private var dragStartMouseGlobal: NSPoint?
    private var dragStartWindowOrigin: NSPoint?
    private var resizeStartMouseGlobal: NSPoint?
    private var resizeStartWindowFrame: NSRect?
    private var isProgrammaticFrameUpdate: Bool = false
    /// Custom Region being recorded. While set, positions are reported relative to it, not to the screen.
    private var containerRect: CGRect?

    public var windowID: CGWindowID? {
        guard let num = panel?.windowNumber, num > 0 else { return nil }
        return CGWindowID(num)
    }

    public var isVisible: Bool {
        panel?.isVisible ?? false
    }

    public func show(
        pipEngine: WebcamPiPEngine,
        settingsStore: AppSettingsStore,
        onGeometryChanged: @escaping (NormalizedPiPRect, UInt32?) -> Void
    ) {
        self.onGeometryChanged = onGeometryChanged
        let targetScreen = Self.resolvedScreen(for: settingsStore.settings.pipDisplayID)
        let screenFrame = targetScreen?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let normalized = NormalizedPiPRect(
            x: settingsStore.settings.pipNormalizedX,
            y: settingsStore.settings.pipNormalizedY,
            width: settingsStore.settings.pipNormalizedWidth,
            height: settingsStore.settings.pipNormalizedHeight
        )
        let bounded = PiPGeometryMath.boundedFrame(
            in: screenFrame.size,
            normalized: normalized,
            isCustomPositioned: settingsStore.settings.pipIsCustomPositioned,
            margin: 20,
            minSide: 140
        )
        let appKitY = screenFrame.origin.y + max(0, screenFrame.height - bounded.origin.y - bounded.height)
        let targetFrame = NSRect(
            x: screenFrame.origin.x + bounded.origin.x,
            y: appKitY,
            width: bounded.width,
            height: bounded.height
        )

        if let existing = panel {
            isProgrammaticFrameUpdate = true
            existing.setFrame(targetFrame, display: true, animate: false)
            isProgrammaticFrameUpdate = false
            existing.orderFrontRegardless()
            return
        }

        let initialFrame = targetFrame

        let newPanel = DraggablePiPPanel(
            contentRect: initialFrame,
            styleMask: [.borderless, .resizable, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.level = .floating
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        newPanel.hasShadow = true
        newPanel.isMovable = true
        newPanel.isMovableByWindowBackground = true
        newPanel.minSize = NSSize(width: 120, height: 120)
        newPanel.maxSize = NSSize(width: 600, height: 600)
        newPanel.aspectRatio = NSSize(width: 1, height: 1)
        newPanel.sharingType = .none
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        newPanel.delegate = self

        let rootView = PiPBubbleOverlayView(
            pipEngine: pipEngine,
            settingsStore: settingsStore,
            onDragChanged: { [weak self] in
                self?.handleDragChanged()
            },
            onDragEnded: { [weak self] in
                self?.handleDragEnded()
            },
            onResizeChanged: { [weak self] in
                self?.handleResizeChanged()
            },
            onResizeEnded: { [weak self] in
                self?.handleResizeEnded()
            },
            onClose: { [weak self] in
                settingsStore.settings.pipEnabled = false
                self?.hide()
                pipEngine.stop() // Closing the bubble must also turn the camera off
            }
        )
        newPanel.contentView = FirstMouseHostingView(rootView: rootView)
        newPanel.orderFrontRegardless()
        self.panel = newPanel
    }

    public func hide() {
        containerRect = nil
        panel?.orderOut(nil)
    }

    /// Reports positions relative to the screen again once a Custom Region recording has ended.
    public func endContainedPlacement() {
        containerRect = nil
    }

    public func positionInsideGlobalRect(
        _ globalRect: CGRect,
        normalized: NormalizedPiPRect,
        isCustomPositioned: Bool
    ) {
        guard let panel else { return }
        containerRect = globalRect
        let bounded = PiPGeometryMath.boundedFrame(
            in: globalRect.size,
            normalized: normalized,
            isCustomPositioned: isCustomPositioned,
            margin: 16,
            minSide: 120
        )
        let appKitY = globalRect.origin.y + max(0, globalRect.height - bounded.origin.y - bounded.height)
        let frame = NSRect(
            x: globalRect.origin.x + bounded.origin.x,
            y: appKitY,
            width: bounded.width,
            height: bounded.height
        )
        isProgrammaticFrameUpdate = true
        panel.setFrame(frame, display: true, animate: false)
        isProgrammaticFrameUpdate = false
    }

    public func resetFrame(to normalized: NormalizedPiPRect, targetScreen: NSScreen? = nil) {
        guard let panel else { return }
        containerRect = nil
        let screenFrame = (targetScreen ?? panel.screen ?? NSScreen.main ?? NSScreen.screens.first)?.frame
            ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let bounded = PiPGeometryMath.boundedFrame(
            in: screenFrame.size,
            normalized: normalized,
            isCustomPositioned: false,
            margin: 20,
            minSide: 140
        )
        let appKitY = screenFrame.origin.y + max(0, screenFrame.height - bounded.origin.y - bounded.height)
        let rect = NSRect(x: screenFrame.origin.x + bounded.origin.x, y: appKitY, width: bounded.width, height: bounded.height)
        isProgrammaticFrameUpdate = true
        panel.setFrame(rect, display: true, animate: false)
        isProgrammaticFrameUpdate = false
    }

    private func handleDragChanged() {
        guard let panel else { return }
        let currentMouse = NSEvent.mouseLocation
        if dragStartMouseGlobal == nil {
            dragStartMouseGlobal = currentMouse
            dragStartWindowOrigin = panel.frame.origin
        }
        guard let startMouse = dragStartMouseGlobal, let startOrigin = dragStartWindowOrigin else { return }
        var newOrigin = NSPoint(
            x: startOrigin.x + (currentMouse.x - startMouse.x),
            y: startOrigin.y + (currentMouse.y - startMouse.y)
        )
        // When recording a Custom Region (including multi-display regions), allow the PiP bubble
        // to reach every edge and corner (top, bottom, left, right) strictly inside the region borders.
        if let bounds = containerRect {
            let minX = bounds.minX
            let maxX = max(minX, bounds.maxX - panel.frame.width)
            let minY = bounds.minY
            let maxY = max(minY, bounds.maxY - panel.frame.height)
            newOrigin.x = min(max(minX, newOrigin.x), maxX)
            newOrigin.y = min(max(minY, newOrigin.y), maxY)
        }
        panel.setFrameOrigin(newOrigin)
        publishGeometry()
    }

    private func handleDragEnded() {
        dragStartMouseGlobal = nil
        dragStartWindowOrigin = nil
        publishGeometry()
    }

    private func handleResizeChanged() {
        guard let panel else { return }
        let currentMouse = NSEvent.mouseLocation
        if resizeStartMouseGlobal == nil {
            resizeStartMouseGlobal = currentMouse
            resizeStartWindowFrame = panel.frame
        }
        guard let startMouse = resizeStartMouseGlobal, let startFrame = resizeStartWindowFrame else { return }
        let dx = currentMouse.x - startMouse.x
        let dy = startMouse.y - currentMouse.y // dragging downward increases height in AppKit coords
        let delta = max(dx, dy)
        var maxSide: CGFloat = 600
        if let bounds = containerRect {
            maxSide = min(600, max(120, min(bounds.width, bounds.height)))
        }
        let newSide = min(maxSide, max(120, startFrame.width + delta))
        // Keep top-left corner anchored while resizing from bottom-right, clamped inside containerRect if set
        var newX = startFrame.minX
        var newY = startFrame.maxY - newSide
        if let bounds = containerRect {
            newX = min(max(bounds.minX, newX), max(bounds.minX, bounds.maxX - newSide))
            newY = min(max(bounds.minY, newY), max(bounds.minY, bounds.maxY - newSide))
        }
        let newFrame = NSRect(x: newX, y: newY, width: newSide, height: newSide)
        panel.setFrame(newFrame, display: true)
        publishGeometry()
    }

    private func handleResizeEnded() {
        resizeStartMouseGlobal = nil
        resizeStartWindowFrame = nil
        publishGeometry()
    }

    public func windowDidMove(_ notification: Notification) {
        publishGeometry()
    }

    public func windowDidResize(_ notification: Notification) {
        publishGeometry()
    }

    private static func resolvedScreen(for displayID: UInt32?) -> NSScreen? {
        if let savedID = displayID,
           let matched = NSScreen.screens.first(where: {
               ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == savedID
           }) {
            return matched
        }
        return NSScreen.main ?? NSScreen.screens.first
    }

    private func publishGeometry() {
        guard !isProgrammaticFrameUpdate, let panel else { return }
        // Uses the current display the bubble was dragged onto (supports multi-display setups!)
        let activeScreen = panel.screen ?? NSScreen.main ?? NSScreen.screens.first
        let screenFrame = containerRect ?? activeScreen?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let normalized = PiPGeometryMath.normalizedRect(fromAppKitWindowFrame: panel.frame, screenFrame: screenFrame)
        let displayID: UInt32? = containerRect == nil
            ? (activeScreen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
            : nil
        onGeometryChanged?(normalized, displayID)
    }
}

private struct PiPBubbleOverlayView: View {
    @ObservedObject var pipEngine: WebcamPiPEngine
    @ObservedObject var settingsStore: AppSettingsStore
    let onDragChanged: () -> Void
    let onDragEnded: () -> Void
    let onResizeChanged: () -> Void
    let onResizeEnded: () -> Void
    let onClose: () -> Void

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            ZStack {
                // Interactive drag hit surface so click-and-hold repositions across any display even in Transparent mode
                Color.black.opacity(0.01)

                if let cgImage = pipEngine.previewImage {
                    Image(decorative: cgImage, scale: 1.0)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(width: side, height: side)
                } else {
                    ZStack {
                        if settingsStore.settings.pipShape == .circle {
                            Circle()
                                .fill(Color.black.opacity(0.85))
                                .overlay(Circle().stroke(Color.white, lineWidth: 2))
                        } else {
                            Rectangle()
                                .fill(Color.black.opacity(0.85))
                                .overlay(Rectangle().stroke(Color.white, lineWidth: 2))
                        }
                        Text("Camera Starting…")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(Color.white)
                    }
                    .frame(width: side, height: side)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { _ in onDragChanged() }
                    .onEnded { _ in onDragEnded() }
            )
            .overlay(alignment: .topTrailing) {
                Button(action: onClose) {
                    ZStack {
                        Circle()
                            .fill(Color(red: 1.0, green: 0.23, blue: 0.19))
                            .frame(width: 24, height: 24)
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Color.white)
                    }
                }
                .buttonStyle(.plain)
                .padding(4)
                .help("Hide PiP Webcam Bubble (not captured in recording)")
            }
            .overlay(alignment: .bottomTrailing) {
                Circle()
                    .fill(Color.white)
                    .overlay(Circle().stroke(Color.black, lineWidth: 1.5))
                    .frame(width: 24, height: 24)
                    .overlay(
                        Text("⤢")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Color.black)
                    )
                    .padding(4)
                    .contentShape(Circle())
                    .highPriorityGesture(
                        DragGesture(minimumDistance: 1)
                            .onChanged { _ in onResizeChanged() }
                            .onEnded { _ in onResizeEnded() }
                    )
                    .help("Drag to resize PiP Webcam Bubble")
            }
        }
    }
}
