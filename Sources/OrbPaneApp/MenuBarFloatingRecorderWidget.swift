import AppKit
import SwiftUI
import OrbPaneCore

public enum MenuBarWidgetRecordingState: Equatable {
    case idle
    case countdown
    case recording
    case paused
}

private enum WidgetResizeZone: Equatable {
    case none
    case top
    case bottom
    case left
    case right
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight
}

/// Generates crisp vector double-headed red resize cursors (vertical, horizontal, and both diagonals)
/// with a subtle white halo so they stand out sharply on both dark menu bars and light windows.
@MainActor
private enum RedResizeCursorFactory {
    private static var cache: [WidgetResizeZone: NSCursor] = [:]

    static func cursor(for zone: WidgetResizeZone) -> NSCursor {
        if let cached = cache[zone] { return cached }
        let angleDegrees: CGFloat
        switch zone {
        case .left, .right:
            angleDegrees = 0
        case .top, .bottom:
            angleDegrees = 90
        case .topRight, .bottomLeft:
            angleDegrees = 45
        case .topLeft, .bottomRight:
            angleDegrees = -45
        case .none:
            return .arrow
        }

        let size = NSSize(width: 24, height: 24)
        let image = NSImage(size: size, flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.saveGState()
            ctx.translateBy(x: rect.midX, y: rect.midY)
            ctx.rotate(by: angleDegrees * .pi / 180.0)

            let arrowPath = CGMutablePath()
            // Horizontal double-headed arrow centered at origin, length 18 pt
            // Shaft
            arrowPath.move(to: CGPoint(x: -5.5, y: 0))
            arrowPath.addLine(to: CGPoint(x: 5.5, y: 0))
            // Left arrowhead
            arrowPath.move(to: CGPoint(x: -9.0, y: 0))
            arrowPath.addLine(to: CGPoint(x: -4.2, y: 4.4))
            arrowPath.move(to: CGPoint(x: -9.0, y: 0))
            arrowPath.addLine(to: CGPoint(x: -4.2, y: -4.4))
            // Right arrowhead
            arrowPath.move(to: CGPoint(x: 9.0, y: 0))
            arrowPath.addLine(to: CGPoint(x: 4.2, y: 4.4))
            arrowPath.move(to: CGPoint(x: 9.0, y: 0))
            arrowPath.addLine(to: CGPoint(x: 4.2, y: -4.4))

            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)

            // Crisp white halo underneath for visibility on dark menu bars
            ctx.addPath(arrowPath)
            ctx.setStrokeColor(NSColor.white.cgColor)
            ctx.setLineWidth(4.4)
            ctx.strokePath()

            // Vivid red double-headed arrow on top
            ctx.addPath(arrowPath)
            ctx.setStrokeColor(NSColor.systemRed.cgColor)
            ctx.setLineWidth(2.4)
            ctx.strokePath()

            ctx.restoreGState()
            return true
        }

        let cursor = NSCursor(image: image, hotSpot: NSPoint(x: 12, y: 12))
        cache[zone] = cursor
        return cursor
    }
}

/// Unconstrained floating panel that hovers freely above the macOS menu bar and across all
/// connected live displays without macOS clamping it below the menu bar.
private final class FloatingRecorderWidgetPanel: NSPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        let union = MultiDisplayRegionMath.unionFrame(of: NSScreen.screens.map(\.frame))
        let w = min(frameRect.width, union.width)
        let h = min(frameRect.height, union.height)
        let x = min(max(union.minX, frameRect.origin.x), max(union.minX, union.maxX - w))
        let y = min(max(union.minY, frameRect.origin.y), max(union.minY, union.maxY - h))
        return NSRect(x: x, y: y, width: w, height: h)
    }
}

/// Interactive AppKit container hosting the SwiftUI timer + Start/Stop widget.
/// - Hovering any of the 4 borders or 4 corners shows a double-headed red arrow cursor and drags to resize.
/// - Clicking and holding anywhere on the widget drags it smoothly across menu bars and all connected displays.
/// - A quick click on the right-hand action button triggers Start Recording / Cancel Timer / Stop Recording.
private final class FloatingRecorderWidgetHostView: NSView {
    private let hostingView: NSHostingView<FloatingRecorderWidgetContentView>
    private var trackingArea: NSTrackingArea?
    private var activeZone: WidgetResizeZone = .none
    private var dragStartMouse: NSPoint?
    private var dragStartFrame: NSRect?
    private var didMoveBeyondClickThreshold = false
    private var primaryButtonHitRectInView: NSRect = .zero
    private var stopButtonHitRectInView: NSRect = .zero
    private var currentState: MenuBarWidgetRecordingState = .idle

    var onFrameChanged: ((NSRect) -> Void)?
    var onPrimaryActionClicked: (() -> Void)?
    var onStopActionClicked: (() -> Void)?

    private let minSize = NSSize(width: 150, height: 24)
    private let maxSize = NSSize(width: 520, height: 96)

    init(rootView: FloatingRecorderWidgetContentView, frame: NSRect) {
        self.hostingView = NSHostingView(rootView: rootView)
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        hostingView.frame = bounds
        hostingView.autoresizingMask = [.width, .height]
        addSubview(hostingView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updateContent(_ rootView: FloatingRecorderWidgetContentView) {
        currentState = rootView.state
        hostingView.rootView = rootView
    }

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Intercept all mouse events at this container level so click-and-hold anywhere on the widget
    /// (including over the timer or button) can drag, borders/corners resize with red arrows,
    /// and a quick click inside the right-hand button region triggers the action.
    override func hitTest(_ point: NSPoint) -> NSView? {
        bounds.contains(point) ? self : nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    private func zone(for localPoint: NSPoint) -> WidgetResizeZone {
        let edgeInset: CGFloat = 6.5
        let cornerInset: CGFloat = 11.0

        let nearLeft = localPoint.x <= edgeInset
        let nearRight = localPoint.x >= bounds.width - edgeInset
        let nearBottom = localPoint.y <= edgeInset
        let nearTop = localPoint.y >= bounds.height - edgeInset

        let cornerLeft = localPoint.x <= cornerInset
        let cornerRight = localPoint.x >= bounds.width - cornerInset
        let cornerBottom = localPoint.y <= cornerInset
        let cornerTop = localPoint.y >= bounds.height - cornerInset

        if cornerTop && cornerLeft { return .topLeft }
        if cornerTop && cornerRight { return .topRight }
        if cornerBottom && cornerLeft { return .bottomLeft }
        if cornerBottom && cornerRight { return .bottomRight }
        if nearTop { return .top }
        if nearBottom { return .bottom }
        if nearLeft { return .left }
        if nearRight { return .right }
        return .none
    }

    private func updateCursor(for localPoint: NSPoint) {
        let z = zone(for: localPoint)
        if z != .none {
            RedResizeCursorFactory.cursor(for: z).set()
        } else {
            NSCursor.arrow.set()
        }
    }

    override func mouseEntered(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        updateCursor(for: pt)
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        updateCursor(for: pt)
    }

    override func cursorUpdate(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        updateCursor(for: pt)
    }

    override func mouseExited(with event: NSEvent) {
        if dragStartMouse == nil {
            NSCursor.arrow.set()
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard let win = window else { return }
        let localPt = convert(event.locationInWindow, from: nil)
        activeZone = zone(for: localPt)
        dragStartMouse = NSEvent.mouseLocation
        dragStartFrame = win.frame
        didMoveBeyondClickThreshold = false

        let inset: CGFloat = 6.5
        if currentState == .recording || currentState == .paused {
            // [Timer ~36%] [Pause/Resume ~34%] [Stop ~30%]
            let primaryStart = bounds.width * 0.36
            let stopStart = bounds.width * 0.70
            primaryButtonHitRectInView = NSRect(
                x: primaryStart,
                y: inset,
                width: max(0, stopStart - primaryStart),
                height: max(0, bounds.height - inset * 2)
            )
            stopButtonHitRectInView = NSRect(
                x: stopStart,
                y: inset,
                width: max(0, bounds.width - stopStart - inset),
                height: max(0, bounds.height - inset * 2)
            )
        } else {
            // [Timer ~40%] [Start Recording / Cancel Timer ~60%]
            primaryButtonHitRectInView = NSRect(
                x: bounds.width * 0.40,
                y: inset,
                width: max(0, bounds.width * 0.60 - inset),
                height: max(0, bounds.height - inset * 2)
            )
            stopButtonHitRectInView = .zero
        }

        if activeZone != .none {
            RedResizeCursorFactory.cursor(for: activeZone).set()
        } else {
            NSCursor.closedHand.set()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let win = window,
              let startMouse = dragStartMouse,
              let startFrame = dragStartFrame else { return }

        let now = NSEvent.mouseLocation
        let dx = now.x - startMouse.x
        let dy = now.y - startMouse.y
        if hypot(dx, dy) >= 3.5 {
            didMoveBeyondClickThreshold = true
        }

        let unionBounds = MultiDisplayRegionMath.unionFrame(of: NSScreen.screens.map(\.frame))

        if activeZone == .none {
            // Free drag across menu bars, desktop, and all connected displays
            let nextX = min(max(unionBounds.minX, startFrame.origin.x + dx), max(unionBounds.minX, unionBounds.maxX - startFrame.width))
            let nextY = min(max(unionBounds.minY, startFrame.origin.y + dy), max(unionBounds.minY, unionBounds.maxY - startFrame.height))
            let nextFrame = NSRect(x: nextX, y: nextY, width: startFrame.width, height: startFrame.height)
            win.setFrame(nextFrame, display: true)
            onFrameChanged?(nextFrame)
            return
        }

        // 8-way border & corner resize with red double-headed arrow cursor
        RedResizeCursorFactory.cursor(for: activeZone).set()
        var nextX = startFrame.origin.x
        var nextY = startFrame.origin.y
        var nextW = startFrame.width
        var nextH = startFrame.height

        switch activeZone {
        case .right:
            nextW = min(max(minSize.width, startFrame.width + dx), min(maxSize.width, unionBounds.maxX - startFrame.minX))
        case .left:
            let rightEdge = startFrame.maxX
            let proposedLeft = min(max(unionBounds.minX, startFrame.minX + dx), rightEdge - minSize.width)
            let clampedW = min(maxSize.width, rightEdge - proposedLeft)
            nextX = rightEdge - clampedW
            nextW = clampedW
        case .top:
            nextH = min(max(minSize.height, startFrame.height + dy), min(maxSize.height, unionBounds.maxY - startFrame.minY))
        case .bottom:
            let topEdge = startFrame.maxY
            let proposedBottom = min(max(unionBounds.minY, startFrame.minY + dy), topEdge - minSize.height)
            let clampedH = min(maxSize.height, topEdge - proposedBottom)
            nextY = topEdge - clampedH
            nextH = clampedH
        case .topRight:
            nextW = min(max(minSize.width, startFrame.width + dx), min(maxSize.width, unionBounds.maxX - startFrame.minX))
            nextH = min(max(minSize.height, startFrame.height + dy), min(maxSize.height, unionBounds.maxY - startFrame.minY))
        case .bottomRight:
            nextW = min(max(minSize.width, startFrame.width + dx), min(maxSize.width, unionBounds.maxX - startFrame.minX))
            let topEdge = startFrame.maxY
            let proposedBottom = min(max(unionBounds.minY, startFrame.minY + dy), topEdge - minSize.height)
            let clampedH = min(maxSize.height, topEdge - proposedBottom)
            nextY = topEdge - clampedH
            nextH = clampedH
        case .topLeft:
            let rightEdge = startFrame.maxX
            let proposedLeft = min(max(unionBounds.minX, startFrame.minX + dx), rightEdge - minSize.width)
            let clampedW = min(maxSize.width, rightEdge - proposedLeft)
            nextX = rightEdge - clampedW
            nextW = clampedW
            nextH = min(max(minSize.height, startFrame.height + dy), min(maxSize.height, unionBounds.maxY - startFrame.minY))
        case .bottomLeft:
            let rightEdge = startFrame.maxX
            let proposedLeft = min(max(unionBounds.minX, startFrame.minX + dx), rightEdge - minSize.width)
            let clampedW = min(maxSize.width, rightEdge - proposedLeft)
            nextX = rightEdge - clampedW
            nextW = clampedW
            let topEdge = startFrame.maxY
            let proposedBottom = min(max(unionBounds.minY, startFrame.minY + dy), topEdge - minSize.height)
            let clampedH = min(maxSize.height, topEdge - proposedBottom)
            nextY = topEdge - clampedH
            nextH = clampedH
        case .none:
            break
        }

        let nextFrame = NSRect(x: nextX, y: nextY, width: nextW, height: nextH)
        win.setFrame(nextFrame, display: true)
        onFrameChanged?(nextFrame)
    }

    override func mouseUp(with event: NSEvent) {
        let localPt = convert(event.locationInWindow, from: nil)
        let wasSimpleClick = !didMoveBeyondClickThreshold && activeZone == .none
        let clickedStop = wasSimpleClick && stopButtonHitRectInView.contains(localPt)
        let clickedPrimary = wasSimpleClick && !clickedStop && primaryButtonHitRectInView.contains(localPt)

        dragStartMouse = nil
        dragStartFrame = nil
        activeZone = .none
        didMoveBeyondClickThreshold = false
        updateCursor(for: localPt)

        if clickedStop {
            onStopActionClicked?()
        } else if clickedPrimary {
            onPrimaryActionClicked?()
        }
    }
}

private struct FloatingRecorderWidgetContentView: View {
    let timerLabel: String
    let primaryActionLabel: String
    let showStopButton: Bool
    let state: MenuBarWidgetRecordingState

    var body: some View {
        GeometryReader { geo in
            let scale = max(0.82, min(geo.size.height / 28.0, geo.size.width / 210.0))
            let dotSize = max(6, 7.5 * scale)
            let timerFontSize = max(10, 12.0 * scale)
            let buttonFontSize = max(9.5, 11.0 * scale)
            let cornerRadius = min(geo.size.height / 2.0, 14 * scale)

            HStack(spacing: max(4, 6 * scale)) {
                HStack(spacing: max(3.5, 5 * scale)) {
                    Circle()
                        .fill(state == .recording ? Color.red : (state == .paused ? Color.yellow : Color.white))
                        .frame(width: dotSize, height: dotSize)
                    Text(timerLabel)
                        .font(.system(size: timerFontSize, weight: .bold).monospacedDigit())
                        .foregroundStyle(Color.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                .padding(.leading, max(8, 10 * scale))

                Spacer(minLength: 2)

                HStack(spacing: max(4, 5 * scale)) {
                    Text(primaryActionLabel)
                        .font(.system(size: buttonFontSize, weight: .bold))
                        .foregroundStyle(Color.black)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .padding(.horizontal, max(7, 9 * scale))
                        .frame(maxHeight: .infinity)
                        .background(
                            RoundedRectangle(cornerRadius: max(5, cornerRadius - 4), style: .continuous)
                                .fill(Color.white)
                        )

                    if showStopButton {
                        Text("Stop")
                            .font(.system(size: buttonFontSize, weight: .bold))
                            .foregroundStyle(Color.black)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                            .padding(.horizontal, max(7, 9 * scale))
                            .frame(maxHeight: .infinity)
                            .background(
                                RoundedRectangle(cornerRadius: max(5, cornerRadius - 4), style: .continuous)
                                    .fill(Color.white)
                            )
                    }
                }
                .padding(.trailing, max(3, 4 * scale))
                .padding(.vertical, max(2.5, 3.5 * scale))
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color.black.opacity(0.94))
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .stroke(Color.white.opacity(0.88), lineWidth: max(1.0, 1.2 * scale))
                    )
            )
        }
        .background(Color.clear)
    }
}

@MainActor
public final class MenuBarFloatingRecorderWidgetController {
    private var panel: NSPanel?
    private var hostView: FloatingRecorderWidgetHostView?
    private weak var settingsStore: AppSettingsStore?

    public init() {}

    public var windowID: CGWindowID? {
        guard let num = panel?.windowNumber, num > 0 else { return nil }
        return CGWindowID(num)
    }

    public func showOrUpdate(
        timerLabel: String,
        primaryActionLabel: String,
        showStopButton: Bool,
        state: MenuBarWidgetRecordingState,
        settingsStore: AppSettingsStore,
        onPrimaryAction: @escaping () -> Void,
        onStopAction: @escaping () -> Void
    ) {
        self.settingsStore = settingsStore

        let content = FloatingRecorderWidgetContentView(
            timerLabel: timerLabel,
            primaryActionLabel: primaryActionLabel,
            showStopButton: showStopButton,
            state: state
        )

        if let existing = panel, let hostView {
            hostView.updateContent(content)
            hostView.onPrimaryActionClicked = onPrimaryAction
            hostView.onStopActionClicked = onStopAction
            if !existing.isVisible {
                existing.orderFrontRegardless()
            }
            return
        }

        let initialFrame = Self.restoredFrame(from: settingsStore.settings)
        let host = FloatingRecorderWidgetHostView(
            rootView: content,
            frame: NSRect(origin: .zero, size: initialFrame.size)
        )
        host.onPrimaryActionClicked = onPrimaryAction
        host.onStopActionClicked = onStopAction
        host.onFrameChanged = { [weak self] newFrame in
            self?.persistFrame(newFrame)
        }

        let newPanel = FloatingRecorderWidgetPanel(
            contentRect: initialFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        newPanel.hasShadow = true
        newPanel.acceptsMouseMovedEvents = true
        newPanel.sharingType = .none
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        newPanel.contentView = host
        newPanel.orderFrontRegardless()

        self.hostView = host
        self.panel = newPanel
    }

    public func hide() {
        panel?.orderOut(nil)
        panel = nil
        hostView = nil
    }

    private func persistFrame(_ frame: NSRect) {
        guard let settingsStore else { return }
        let center = CGPoint(x: frame.midX, y: frame.midY)
        let targetScreen = NSScreen.screens.first(where: { $0.frame.contains(center) })
            ?? panel?.screen
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let screenFrame = targetScreen?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let displayID = (targetScreen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value

        let normX = min(max(Double((frame.origin.x - screenFrame.origin.x) / max(screenFrame.width, 1)), 0.0), 1.0)
        let normY = min(max(Double((frame.origin.y - screenFrame.origin.y) / max(screenFrame.height, 1)), 0.0), 1.0)

        settingsStore.settings.menuBarWidgetNormalizedX = normX
        settingsStore.settings.menuBarWidgetNormalizedY = normY
        settingsStore.settings.menuBarWidgetDisplayID = displayID
        settingsStore.settings.menuBarWidgetWidth = Double(frame.width)
        settingsStore.settings.menuBarWidgetHeight = Double(frame.height)
    }

    private static func restoredFrame(from settings: AppSettings) -> NSRect {
        let size = NSSize(
            width: min(max(CGFloat(settings.menuBarWidgetWidth), 150), 520),
            height: min(max(CGFloat(settings.menuBarWidgetHeight), 24), 96)
        )

        let matchedScreen: NSScreen? = {
            if let savedID = settings.menuBarWidgetDisplayID,
               let screen = NSScreen.screens.first(where: {
                   ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == savedID
               }) {
                return screen
            }
            return NSScreen.main ?? NSScreen.screens.first
        }()

        let screenFrame = matchedScreen?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        if let normX = settings.menuBarWidgetNormalizedX,
           let normY = settings.menuBarWidgetNormalizedY {
            let rawX = screenFrame.origin.x + CGFloat(normX) * screenFrame.width
            let rawY = screenFrame.origin.y + CGFloat(normY) * screenFrame.height
            let x = min(max(screenFrame.minX, rawX), max(screenFrame.minX, screenFrame.maxX - size.width))
            let y = min(max(screenFrame.minY, rawY), max(screenFrame.minY, screenFrame.maxY - size.height))
            return NSRect(x: x, y: y, width: size.width, height: size.height)
        }

        // First-launch default: place cleanly at top-right just below the macOS menu bar
        // so it NEVER blocks OrbPane's File / Edit / View / Window menu bar items on first launch.
        let visible = matchedScreen?.visibleFrame ?? screenFrame
        let x = max(visible.minX, visible.maxX - size.width - 18)
        let y = max(visible.minY, visible.maxY - size.height - 8)
        return NSRect(x: x, y: y, width: size.width, height: size.height)
    }
}
