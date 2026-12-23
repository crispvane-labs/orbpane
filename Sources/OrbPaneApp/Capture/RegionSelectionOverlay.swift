import AppKit
import SwiftUI
import OrbPaneCore

/// Multi-display NSPanel subclass that allows dragging and resizing the Custom Region box
/// across ALL connected live displays while stopping every border strictly at the outer edges
/// (minX, maxX, minY, maxY) of the connected display envelope.
private final class MultiDisplayOverlayPanel: NSPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        let bounds = MultiDisplayRegionMath.unionFrame(of: NSScreen.screens.map(\.frame))
        let w = min(frameRect.width, bounds.width)
        let h = min(frameRect.height, bounds.height)
        let x = min(max(bounds.minX, frameRect.origin.x), max(bounds.minX, bounds.maxX - w))
        let y = min(max(bounds.minY, frameRect.origin.y), max(bounds.minY, bounds.maxY - h))
        return NSRect(x: x, y: y, width: w, height: h)
    }
}

@MainActor
public final class RegionSelectionOverlayController: NSObject, NSWindowDelegate {
    private var panel: NSPanel?
    private var resizeHandlePanel: NSPanel?
    private var moveHandlePanel: NSPanel?
    private var hiddenWindows: [NSWindow] = []

    public override init() {
        super.init()
    }

    public var isPresented: Bool { panel != nil }

    public func present(
        initialNormalized: NormalizedRegionRect,
        pipEngine: WebcamPiPEngine,
        settingsStore: AppSettingsStore,
        onStartRecording: @escaping (NormalizedRegionRect, CGDirectDisplayID?, CGRect) -> Void,
        onCancel: @escaping () -> Void
    ) {
        dismiss()
        guard let screen = NSScreen.main ?? NSScreen.screens.first else {
            onCancel()
            return
        }

        // Auto-hide visible OrbPane main/settings windows so the desktop is unobstructed
        hiddenWindows = NSApp.windows.filter { win in
            win.isVisible && !(win is NSPanel)
        }
        for win in hiddenWindows {
            win.orderOut(nil)
        }

        if settingsStore.settings.pipEnabled && !pipEngine.isRunning {
            pipEngine.syncConfig(from: settingsStore.settings)
            Task { await pipEngine.start() }
        }

        let displayFrame = screen.frame
        let visibleFrame = screen.visibleFrame.insetBy(dx: 24, dy: 24)
        let initialTopLeft = CaptureRegionMath.sourceRect(from: initialNormalized, displaySize: displayFrame.size)
        let rawAppKitY = displayFrame.origin.y + (displayFrame.height - initialTopLeft.origin.y - initialTopLeft.height)
        let rawWidth = max(initialTopLeft.width, 360)
        let rawHeight = max(initialTopLeft.height, 260)
        // Keep initial box comfortably inside visibleFrame (away from menu bar & Dock) while still
        // allowing the user to drag/resize to any screen edge or across multiple displays.
        let clampedW = min(rawWidth, max(360, visibleFrame.width))
        let clampedH = min(rawHeight, max(260, visibleFrame.height))
        let clampedX = min(max(visibleFrame.minX, displayFrame.origin.x + initialTopLeft.origin.x), max(visibleFrame.minX, visibleFrame.maxX - clampedW))
        let clampedY = min(max(visibleFrame.minY, rawAppKitY), max(visibleFrame.minY, visibleFrame.maxY - clampedH))
        let initialGlobal = NSRect(
            x: clampedX,
            y: clampedY,
            width: clampedW,
            height: clampedH
        )

        let overlayPanel = MultiDisplayOverlayPanel(
            contentRect: initialGlobal,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        overlayPanel.level = .floating
        overlayPanel.isOpaque = false
        overlayPanel.backgroundColor = .clear
        overlayPanel.hasShadow = false
        overlayPanel.isMovableByWindowBackground = true
        overlayPanel.acceptsMouseMovedEvents = true
        overlayPanel.minSize = NSSize(width: 280, height: 200)
        overlayPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let rootView = RegionFrameOverlayView(
            pipEngine: pipEngine,
            settingsStore: settingsStore,
            onResizeEdge: { [weak self] edge, dx, dy in
                self?.resizeEdge(edge, deltaX: dx, deltaY: dy)
            },
            onStartRecording: { [weak self, weak overlayPanel] in
                guard let overlayPanel else { return }
                // Use the exact multi-display global frame (supports spanning 2+ connected live displays!)
                let globalFrame = overlayPanel.frame
                let targetScreen = overlayPanel.screen ?? screen
                let targetDisplayFrame = targetScreen.frame
                let targetDisplayID: CGDirectDisplayID? = (targetScreen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)
                    .map { CGDirectDisplayID($0.uint32Value) }
                let localRect = CaptureRegionMath.appKitToDisplayLocalRect(globalFrame, displayFrame: targetDisplayFrame)
                let normalized = CaptureRegionMath.normalizedRect(from: localRect, displaySize: targetDisplayFrame.size)
                // Keep OrbPane's home window hidden during the Custom Region recording;
                // ScreenCaptureEngine.stopRecording() restores it once recording stops.
                self?.dismiss()
                onStartRecording(normalized, targetDisplayID, globalFrame)
            },
            onCancel: { [weak self] in
                self?.dismissAndRestoreWindows()
                onCancel()
            }
        )

        overlayPanel.contentView = NSHostingView(rootView: rootView)
        overlayPanel.delegate = self
        overlayPanel.makeKeyAndOrderFront(nil)
        self.panel = overlayPanel

        // Companion "Reposition" (4-way arrow) + "Resize" (⤢) buttons positioned side-by-side
        // at the top-right corner OUTSIDE the Custom Region box without overlapping each other
        let handleSize = NSSize(width: 34, height: 34)
        let origins = Self.outsideTopRightHandleOrigins(
            for: overlayPanel.frame,
            handleSize: handleSize
        )

        let movePanel = MultiDisplayOverlayPanel(
            contentRect: NSRect(origin: origins.moveOrigin, size: handleSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        movePanel.level = .statusBar
        movePanel.isOpaque = false
        movePanel.backgroundColor = .clear
        movePanel.hasShadow = true
        movePanel.sharingType = .none
        movePanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        movePanel.contentView = FirstMouseDragHandleView(
            frame: NSRect(origin: .zero, size: handleSize),
            badge: AnyView(CustomRegionRepositionSymbolBadge())
        ) { [weak self] dx, dy in
            self?.movePanelBy(deltaX: dx, deltaY: dy)
        }
        movePanel.orderFrontRegardless()
        self.moveHandlePanel = movePanel

        let handlePanel = MultiDisplayOverlayPanel(
            contentRect: NSRect(origin: origins.resizeOrigin, size: handleSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        handlePanel.level = .statusBar
        handlePanel.isOpaque = false
        handlePanel.backgroundColor = .clear
        handlePanel.hasShadow = true
        handlePanel.sharingType = .none
        handlePanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        handlePanel.contentView = FirstMouseDragHandleView(
            frame: NSRect(origin: .zero, size: handleSize),
            badge: AnyView(CustomRegionResizeSymbolBadge())
        ) { [weak self] dx, dy in
            self?.resizePanelBy(deltaX: dx, deltaY: dy)
        }
        handlePanel.orderFrontRegardless()
        self.resizeHandlePanel = handlePanel
    }

    public func windowDidMove(_ notification: Notification) {
        syncOutsideHandlePositions()
    }

    public func windowDidResize(_ notification: Notification) {
        syncOutsideHandlePositions()
    }

    private func movePanelBy(deltaX: CGFloat, deltaY: CGFloat) {
        guard let overlayPanel = panel else { return }
        let unionBounds = MultiDisplayRegionMath.unionFrame(of: NSScreen.screens.map(\.frame))
        let current = overlayPanel.frame
        let minX = unionBounds.minX
        let maxX = max(minX, unionBounds.maxX - current.width)
        let minY = unionBounds.minY
        let maxY = max(minY, unionBounds.maxY - current.height)
        let nextX = min(max(minX, current.origin.x + deltaX), maxX)
        let nextY = min(max(minY, current.origin.y + deltaY), maxY)
        overlayPanel.setFrame(NSRect(x: nextX, y: nextY, width: current.width, height: current.height), display: true)
        syncOutsideHandlePositions()
    }

    private func resizePanelBy(deltaX: CGFloat, deltaY: CGFloat) {
        guard let overlayPanel = panel else { return }
        let current = overlayPanel.frame
        // Use the union of ALL connected live displays so the user can enlarge the Custom Region
        // box across 2 or more monitors to record multiple displays simultaneously!
        let unionBounds = MultiDisplayRegionMath.unionFrame(of: NSScreen.screens.map(\.frame))
        let minW: CGFloat = 280
        let minH: CGFloat = 200
        let maxW = max(minW, unionBounds.maxX - current.origin.x)
        let maxH = max(minH, unionBounds.maxY - current.origin.y)
        let nextW = min(max(minW, current.width + deltaX), maxW)
        let nextH = min(max(minH, current.height + deltaY), maxH)
        let nextFrame = NSRect(origin: current.origin, size: NSSize(width: nextW, height: nextH))
        overlayPanel.setFrame(nextFrame, display: true)
        syncOutsideHandlePositions()
    }

    private func resizeEdge(_ edge: CustomRegionBorderEdge, deltaX: CGFloat, deltaY: CGFloat) {
        guard let overlayPanel = panel else { return }
        let current = overlayPanel.frame
        let unionBounds = MultiDisplayRegionMath.unionFrame(of: NSScreen.screens.map(\.frame))
        let minW: CGFloat = 280
        let minH: CGFloat = 200

        var nextX = current.origin.x
        var nextY = current.origin.y
        var nextW = current.width
        var nextH = current.height

        switch edge {
        case .top:
            // Anchor bottom edge; AppKit +deltaY moves top edge higher, -deltaY moves top edge lower
            let maxH = max(minH, unionBounds.maxY - current.minY)
            nextH = min(max(minH, current.height + deltaY), maxH)
        case .bottom:
            // Anchor top edge; AppKit +deltaY moves bottom edge higher (shrinks), -deltaY moves lower (enlarges)
            let topEdge = current.maxY
            let proposedBottom = min(max(unionBounds.minY, current.minY + deltaY), topEdge - minH)
            nextY = proposedBottom
            nextH = topEdge - proposedBottom
        case .left:
            // Anchor right edge; +deltaX moves left edge right (shrinks), -deltaX moves left edge left (enlarges)
            let rightEdge = current.maxX
            let proposedLeft = min(max(unionBounds.minX, current.minX + deltaX), rightEdge - minW)
            nextX = proposedLeft
            nextW = rightEdge - proposedLeft
        case .right:
            // Anchor left edge; +deltaX moves right edge right (enlarges), -deltaX moves right edge left (shrinks)
            let maxW = max(minW, unionBounds.maxX - current.minX)
            nextW = min(max(minW, current.width + deltaX), maxW)
        }

        overlayPanel.setFrame(NSRect(x: nextX, y: nextY, width: nextW, height: nextH), display: true)
        syncOutsideHandlePositions()
    }

    private func syncOutsideHandlePositions() {
        guard let overlayPanel = panel else { return }
        let handleSize = resizeHandlePanel?.frame.size ?? NSSize(width: 34, height: 34)
        let origins = Self.outsideTopRightHandleOrigins(
            for: overlayPanel.frame,
            handleSize: handleSize
        )
        moveHandlePanel?.setFrameOrigin(origins.moveOrigin)
        resizeHandlePanel?.setFrameOrigin(origins.resizeOrigin)
    }

    private static func outsideTopRightHandleOrigins(
        for boxFrame: NSRect,
        handleSize: NSSize
    ) -> (moveOrigin: CGPoint, resizeOrigin: CGPoint) {
        let unionFrame = MultiDisplayRegionMath.unionFrame(of: NSScreen.screens.map(\.frame))
        let gap: CGFloat = 6
        let pairSpacing: CGFloat = 6
        let totalPairWidth = handleSize.width * 2 + pairSpacing

        // Prefer directly above the top-right corner outside the box: [Reposition] [Resize]
        let aboveY = boxFrame.maxY + gap
        if aboveY + handleSize.height <= unionFrame.maxY {
            let rightEdge = min(boxFrame.maxX + gap + handleSize.width, unionFrame.maxX)
            let startX = max(unionFrame.minX, rightEdge - totalPairWidth)
            return (
                moveOrigin: CGPoint(x: startX, y: aboveY),
                resizeOrigin: CGPoint(x: startX + handleSize.width + pairSpacing, y: aboveY)
            )
        }

        // If box touches top edge of union displays, stack vertically immediately to the right
        let rightX = boxFrame.maxX + gap
        if rightX + handleSize.width <= unionFrame.maxX {
            let topY = min(unionFrame.maxY - handleSize.height, boxFrame.maxY - handleSize.height)
            let lowerY = max(unionFrame.minY, topY - handleSize.height - pairSpacing)
            return (
                moveOrigin: CGPoint(x: rightX, y: topY),
                resizeOrigin: CGPoint(x: rightX, y: lowerY)
            )
        }

        // Fallback: side-by-side cleanly clamped to union bounds top-right
        let startX = max(unionFrame.minX, unionFrame.maxX - totalPairWidth)
        let clampedY = max(unionFrame.minY, unionFrame.maxY - handleSize.height)
        return (
            moveOrigin: CGPoint(x: startX, y: clampedY),
            resizeOrigin: CGPoint(x: startX + handleSize.width + pairSpacing, y: clampedY)
        )
    }

    public func dismiss() {
        panel?.delegate = nil
        panel?.orderOut(nil)
        panel = nil
        moveHandlePanel?.orderOut(nil)
        moveHandlePanel = nil
        resizeHandlePanel?.orderOut(nil)
        resizeHandlePanel = nil
    }

    public func restoreHiddenWindows() {
        let toRestore = hiddenWindows
        hiddenWindows = []
        for win in toRestore {
            win.makeKeyAndOrderFront(nil)
        }
        if !toRestore.isEmpty {
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func dismissAndRestoreWindows() {
        dismiss()
        restoreHiddenWindows()
    }
}

/// Click-through, uncaptured dotted boundary frame displayed during live Custom Region recording
/// together with an uncaptured "Stop Recording" button positioned at the top-right corner outside the box.
@MainActor
public final class RecordingRegionBorderOverlayController {
    private var panel: NSPanel?
    private var stopButtonPanel: NSPanel?

    public init() {}

    public var windowID: CGWindowID? {
        guard let num = panel?.windowNumber, num > 0 else { return nil }
        return CGWindowID(num)
    }

    public var stopButtonWindowID: CGWindowID? {
        guard let num = stopButtonPanel?.windowNumber, num > 0 else { return nil }
        return CGWindowID(num)
    }

    public func show(globalAppKitRect: CGRect, onStopRecording: @escaping @MainActor () -> Void) {
        hide()
        let insetFrame = globalAppKitRect.insetBy(dx: -3, dy: -3)
        let borderPanel = MultiDisplayOverlayPanel(
            contentRect: insetFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        borderPanel.level = .floating
        borderPanel.isOpaque = false
        borderPanel.backgroundColor = .clear
        borderPanel.hasShadow = false
        borderPanel.ignoresMouseEvents = true
        borderPanel.sharingType = .none
        borderPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        borderPanel.contentView = NSHostingView(rootView: RecordingRegionBorderView())
        borderPanel.orderFrontRegardless()
        self.panel = borderPanel

        // Place the uncaptured "Stop Recording" button at the top-right corner OUTSIDE the custom region box
        let btnSize = NSSize(width: 146, height: 38)
        let targetScreen = NSScreen.screens.first(where: { $0.frame.intersects(globalAppKitRect) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let screenFrame = targetScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let gap: CGFloat = 8
        let aboveY = insetFrame.maxY + gap
        let btnOrigin: CGPoint
        if aboveY + btnSize.height <= screenFrame.maxY {
            // Directly above the top-right corner of the box
            let x = min(max(screenFrame.minX, insetFrame.maxX - btnSize.width), screenFrame.maxX - btnSize.width)
            btnOrigin = CGPoint(x: x, y: aboveY)
        } else if insetFrame.maxX + gap + btnSize.width <= screenFrame.maxX {
            // Immediately to the right of the top-right corner if box touches the top of the screen
            let y = min(max(screenFrame.minY, insetFrame.maxY - btnSize.height), screenFrame.maxY - btnSize.height)
            btnOrigin = CGPoint(x: insetFrame.maxX + gap, y: y)
        } else {
            // Fallback: immediately below the top-right edge clamped inside visible screen
            let x = min(max(screenFrame.minX, insetFrame.maxX - btnSize.width), screenFrame.maxX - btnSize.width)
            let y = max(screenFrame.minY, min(screenFrame.maxY - btnSize.height, insetFrame.minY - gap - btnSize.height))
            btnOrigin = CGPoint(x: x, y: y)
        }

        let btnPanel = NSPanel(
            contentRect: NSRect(origin: btnOrigin, size: btnSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        btnPanel.level = .statusBar
        btnPanel.isOpaque = false
        btnPanel.backgroundColor = .clear
        btnPanel.hasShadow = true
        btnPanel.ignoresMouseEvents = false
        btnPanel.sharingType = .none
        btnPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        btnPanel.contentView = NSHostingView(rootView: CustomRegionStopButtonView(onStop: onStopRecording))
        btnPanel.orderFrontRegardless()
        self.stopButtonPanel = btnPanel
    }

    public func hide() {
        panel?.orderOut(nil)
        panel = nil
        stopButtonPanel?.orderOut(nil)
        stopButtonPanel = nil
    }
}

private struct CustomRegionStopButtonView: View {
    let onStop: @MainActor () -> Void

    var body: some View {
        MonochromeButton("Stop Recording", isActive: false, minWidth: 140) {
            onStop()
        }
        .padding(2)
        .background(Color.clear)
    }
}

private struct RecordingRegionBorderView: View {
    var body: some View {
        ZStack {
            // Alternate black and white dotted lines for crisp visibility on both light and dark screens
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(Color.black, style: StrokeStyle(lineWidth: 3.5, dash: [10, 10], dashPhase: 0))
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(Color.white, style: StrokeStyle(lineWidth: 3.5, dash: [10, 10], dashPhase: 10))
        }
        .background(Color.clear)
    }
}

/// First-mouse AppKit view for the outside top-right Custom Region drag handles (Reposition & Resize)
/// so dragging works immediately on the first click without activating OrbPane.
private final class FirstMouseDragHandleView: NSView {
    private let onDragDelta: (CGFloat, CGFloat) -> Void
    private var lastScreenPoint: NSPoint?

    init(frame: NSRect, badge: AnyView, onDragDelta: @escaping (CGFloat, CGFloat) -> Void) {
        self.onDragDelta = onDragDelta
        super.init(frame: frame)
        let host = NSHostingView(rootView: badge)
        host.frame = bounds
        host.autoresizingMask = [.width, .height]
        addSubview(host)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        lastScreenPoint = NSEvent.mouseLocation
    }

    override func mouseDragged(with event: NSEvent) {
        let now = NSEvent.mouseLocation
        if let prev = lastScreenPoint {
            let dx = now.x - prev.x
            let dy = now.y - prev.y
            if abs(dx) > 0.1 || abs(dy) > 0.1 {
                onDragDelta(dx, dy)
            }
        }
        lastScreenPoint = now
    }

    override func mouseUp(with event: NSEvent) {
        lastScreenPoint = nil
    }
}

private struct CustomRegionRepositionSymbolBadge: View {
    var body: some View {
        ZStack {
            Circle()
                .fill(Color.white)
                .overlay(Circle().stroke(Color.black, lineWidth: 2.5))
            Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(Color.black)
        }
        .frame(width: 30, height: 30)
        .padding(2)
        .background(Color.clear)
        .help("Click and hold to reposition Custom Region box")
    }
}

private struct CustomRegionResizeSymbolBadge: View {
    var body: some View {
        ZStack {
            Circle()
                .fill(Color.white)
                .overlay(Circle().stroke(Color.black, lineWidth: 2.5))
            Text("⤢")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(Color.black)
        }
        .frame(width: 30, height: 30)
        .padding(2)
        .background(Color.clear)
        .help("Drag to resize Custom Region box")
    }
}

/// Large centered visual countdown overlay (3, 2, 1...) displayed on screen before recording begins,
/// disappearing automatically as soon as the countdown completes.
@MainActor
public final class CountdownOverlayController {
    private var panel: NSPanel?

    public init() {}

    public var windowID: CGWindowID? {
        guard let num = panel?.windowNumber, num > 0 else { return nil }
        return CGWindowID(num)
    }

    public func show(secondsRemaining: Int, onScreen: NSScreen? = nil) {
        let screen = onScreen ?? NSScreen.main ?? NSScreen.screens.first
        let screenFrame = screen?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = NSSize(width: 220, height: 220)
        let frame = NSRect(
            x: screenFrame.midX - size.width / 2.0,
            y: screenFrame.midY - size.height / 2.0,
            width: size.width,
            height: size.height
        )

        let view = CountdownOverlayView(secondsRemaining: secondsRemaining)
        if let existing = panel {
            existing.setFrame(frame, display: true)
            existing.contentView = NSHostingView(rootView: view)
            existing.orderFrontRegardless()
            return
        }

        let newPanel = NSPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.level = .screenSaver
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        newPanel.hasShadow = true
        newPanel.ignoresMouseEvents = true
        newPanel.sharingType = .none
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        newPanel.contentView = NSHostingView(rootView: view)
        newPanel.orderFrontRegardless()
        self.panel = newPanel
    }

    public func hide() {
        panel?.orderOut(nil)
        panel = nil
    }
}

private struct CountdownOverlayView: View {
    let secondsRemaining: Int

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 32, style: .continuous)
                .fill(Color.black.opacity(0.92))
                .overlay(
                    RoundedRectangle(cornerRadius: 32, style: .continuous)
                        .stroke(Color.white, lineWidth: 4)
                )
            VStack(spacing: 4) {
                Text("\(secondsRemaining)")
                    .font(.system(size: 112, weight: .heavy, design: .rounded))
                    .foregroundStyle(Color.white)
                    .monospacedDigit()
                Text("Recording starts…")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color.white)
            }
        }
        .frame(width: 220, height: 220)
    }
}

private enum CustomRegionBorderEdge {
    case top
    case bottom
    case left
    case right
}

/// Interactive AppKit border strip that turns the mouse pointer into a two-headed resize arrow
/// (`NSCursor.resizeUpDown` / `NSCursor.resizeLeftRight`) on hover and resizes that border on drag,
/// even when the Custom Region box is flush against the menu bar or Dock.
private struct CustomRegionBorderResizeStrip: NSViewRepresentable {
    let edge: CustomRegionBorderEdge
    let onDragDelta: (CGFloat, CGFloat) -> Void

    func makeNSView(context: Context) -> BorderResizeNSView {
        BorderResizeNSView(edge: edge, onDragDelta: onDragDelta)
    }

    func updateNSView(_ nsView: BorderResizeNSView, context: Context) {
        nsView.onDragDelta = onDragDelta
    }
}

private final class BorderResizeNSView: NSView {
    let edge: CustomRegionBorderEdge
    var onDragDelta: (CGFloat, CGFloat) -> Void
    private var lastScreenPoint: NSPoint?
    private var trackingArea: NSTrackingArea?

    init(edge: CustomRegionBorderEdge, onDragDelta: @escaping (CGFloat, CGFloat) -> Void) {
        self.edge = edge
        self.onDragDelta = onDragDelta
        super.init(frame: .zero)
        wantsLayer = true
        // Near-invisible 1% alpha fill ensures macOS WindowServer always hit-tests mouse hover
        // and drag on this border strip rather than passing events through transparent pixels.
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.01).cgColor
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private var resizeCursor: NSCursor {
        switch edge {
        case .top, .bottom: return .resizeUpDown
        case .left, .right: return .resizeLeftRight
        }
    }

    override var mouseDownCanMoveWindow: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.white.withAlphaComponent(0.01).setFill()
        dirtyRect.fill()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.acceptsMouseMovedEvents = true
        window?.invalidateCursorRects(for: self)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        window?.invalidateCursorRects(for: self)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect, .cursorUpdate],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: resizeCursor)
    }

    override func cursorUpdate(with event: NSEvent) {
        resizeCursor.set()
    }

    override func mouseEntered(with event: NSEvent) {
        resizeCursor.set()
    }

    override func mouseMoved(with event: NSEvent) {
        resizeCursor.set()
    }

    override func mouseExited(with event: NSEvent) {
        if lastScreenPoint == nil {
            NSCursor.arrow.set()
        }
    }

    override func mouseDown(with event: NSEvent) {
        resizeCursor.set()
        lastScreenPoint = NSEvent.mouseLocation
    }

    override func mouseDragged(with event: NSEvent) {
        resizeCursor.set()
        let now = NSEvent.mouseLocation
        if let prev = lastScreenPoint {
            let dx = now.x - prev.x
            let dy = now.y - prev.y
            if abs(dx) > 0.1 || abs(dy) > 0.1 {
                onDragDelta(dx, dy)
            }
        }
        lastScreenPoint = now
    }

    override func mouseUp(with event: NSEvent) {
        lastScreenPoint = nil
        NSCursor.arrow.set()
    }
}

private struct RegionFrameOverlayView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var pipEngine: WebcamPiPEngine
    @ObservedObject var settingsStore: AppSettingsStore
    let onResizeEdge: (CustomRegionBorderEdge, CGFloat, CGFloat) -> Void
    let onStartRecording: () -> Void
    let onCancel: () -> Void

    @State private var dragStartX: CGFloat?
    @State private var dragStartY: CGFloat?
    @State private var resizeStartSide: CGFloat?

    var body: some View {
        let palette = MonochromePalette.forColorScheme(colorScheme)

        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                // Alternate black and white dotted lines for crisp visibility on both light and dark screens
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(palette.windowBackground.opacity(0.06))
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.black, style: StrokeStyle(lineWidth: 3.5, dash: [10, 10], dashPhase: 0))
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.white, style: StrokeStyle(lineWidth: 3.5, dash: [10, 10], dashPhase: 10))
                }

                // 16pt interactive hover-cursor resize strips along all 4 borders (top, bottom, left, right)
                // so hovering anywhere on the dotted lines shows a two-headed arrow and dragging resizes that border
                CustomRegionBorderResizeStrip(edge: .top) { dx, dy in
                    onResizeEdge(.top, dx, dy)
                }
                .frame(width: geo.size.width, height: 16)
                .position(x: geo.size.width / 2.0, y: 8)
                .zIndex(10)

                CustomRegionBorderResizeStrip(edge: .bottom) { dx, dy in
                    onResizeEdge(.bottom, dx, dy)
                }
                .frame(width: geo.size.width, height: 16)
                .position(x: geo.size.width / 2.0, y: max(8, geo.size.height - 8))
                .zIndex(10)

                CustomRegionBorderResizeStrip(edge: .left) { dx, dy in
                    onResizeEdge(.left, dx, dy)
                }
                .frame(width: 16, height: max(0, geo.size.height - 32))
                .position(x: 8, y: geo.size.height / 2.0)
                .zIndex(10)

                CustomRegionBorderResizeStrip(edge: .right) { dx, dy in
                    onResizeEdge(.right, dx, dy)
                }
                .frame(width: 16, height: max(0, geo.size.height - 32))
                .position(x: max(8, geo.size.width - 8), y: geo.size.height / 2.0)
                .zIndex(10)

                // Centered Custom Region controls
                VStack(spacing: 8) {
                    Text("Drag or resize edges to set Custom Region (\(Int(geo.size.width)) × \(Int(geo.size.height)) pt)")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(palette.primaryText)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(palette.windowBackground)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .stroke(palette.borderColor, lineWidth: 1)
                                )
                        )

                    HStack(spacing: 8) {
                        MonochromeButton("Start Recording", isActive: false, action: onStartRecording)
                        MonochromeButton(
                            settingsStore.settings.pipEnabled ? "PiP On" : "PiP Off",
                            isActive: settingsStore.settings.pipEnabled
                        ) {
                            settingsStore.settings.pipEnabled.toggle()
                            if settingsStore.settings.pipEnabled && !pipEngine.isRunning {
                                pipEngine.syncConfig(from: settingsStore.settings)
                                Task { await pipEngine.start() }
                            }
                        }
                        MonochromeButton("Cancel", isActive: false, action: onCancel)
                    }
                }
                .position(x: geo.size.width / 2.0, y: max(56, geo.size.height * 0.24))

                // Live bounded PiP webcam bubble strictly inside the Custom Region box!
                // Defaults to bottom-right corner and auto-repositions as the box resizes,
                // unless the user drags it elsewhere inside the box (never allowed outside).
                if settingsStore.settings.pipEnabled {
                    let maxAllowedSide = max(84, min(geo.size.width, geo.size.height) - 28)
                    let desiredSide = min(
                        settingsStore.settings.pipNormalizedWidth * geo.size.width,
                        settingsStore.settings.pipNormalizedHeight * geo.size.height
                    )
                    let side = min(max(desiredSide, 84), maxAllowedSide)
                    let pipOrigin: CGPoint = {
                        if !settingsStore.settings.pipIsCustomPositioned {
                            return CGPoint(
                                x: max(0, geo.size.width - side - 14),
                                y: max(0, geo.size.height - side - 14)
                            )
                        }
                        return PiPGeometryMath.clampedOrigin(
                            proposedX: settingsStore.settings.pipNormalizedX * geo.size.width,
                            proposedY: settingsStore.settings.pipNormalizedY * geo.size.height,
                            bubbleSide: side,
                            containerSize: geo.size
                        )
                    }()
                    let pipRect = CGRect(origin: pipOrigin, size: CGSize(width: side, height: side))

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
                                    Text("PiP")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundStyle(Color.white)
                                }
                            }
                        }
                        .frame(width: pipRect.width, height: pipRect.height)
                        .contentShape(Rectangle())
                        .highPriorityGesture(
                            DragGesture(minimumDistance: 1, coordinateSpace: .named("customRegionBox"))
                                .onChanged { value in
                                    if dragStartX == nil {
                                        dragStartX = pipRect.origin.x
                                        dragStartY = pipRect.origin.y
                                    }
                                    let clamped = PiPGeometryMath.clampedOrigin(
                                        proposedX: (dragStartX ?? pipRect.origin.x) + value.translation.width,
                                        proposedY: (dragStartY ?? pipRect.origin.y) + value.translation.height,
                                        bubbleSide: pipRect.width,
                                        containerSize: geo.size
                                    )
                                    settingsStore.settings.pipIsCustomPositioned = true
                                    settingsStore.settings.pipNormalizedX = Double(clamped.x / max(geo.size.width, 1))
                                    settingsStore.settings.pipNormalizedY = Double(clamped.y / max(geo.size.height, 1))
                                    settingsStore.settings.pipNormalizedWidth = Double(pipRect.width / max(geo.size.width, 1))
                                    settingsStore.settings.pipNormalizedHeight = Double(pipRect.height / max(geo.size.height, 1))
                                }
                                .onEnded { _ in
                                    dragStartX = nil
                                    dragStartY = nil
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
                            .contentShape(Circle())
                            .highPriorityGesture(
                                DragGesture(minimumDistance: 1, coordinateSpace: .named("customRegionBox"))
                                    .onChanged { value in
                                        if resizeStartSide == nil {
                                            resizeStartSide = pipRect.width
                                        }
                                        let maxSide = max(84, min(geo.size.width, geo.size.height) - 28)
                                        let delta = max(value.translation.width, value.translation.height)
                                        let nextSide = min(maxSide, max(84, (resizeStartSide ?? pipRect.width) + delta))
                                        settingsStore.settings.pipNormalizedWidth = Double(nextSide / max(geo.size.width, 1))
                                        settingsStore.settings.pipNormalizedHeight = Double(nextSide / max(geo.size.height, 1))
                                    }
                                    .onEnded { _ in
                                        resizeStartSide = nil
                                    }
                            )
                    }
                    .overlay(alignment: .topTrailing) {
                        Button {
                            settingsStore.settings.pipEnabled = false
                        } label: {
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
                        .help("Hide PiP Webcam Bubble")
                    }
                    .frame(width: pipRect.width, height: pipRect.height)
                    .position(x: pipRect.midX, y: pipRect.midY)
                }
            }
            .coordinateSpace(name: "customRegionBox")
            .clipped()
        }
    }
}
