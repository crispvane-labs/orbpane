import AppKit
import SwiftUI
import OrbPaneCore

/// Unconstrained floating NSPanel subclass so the repositionable Keystroke HUD sample can be
/// dragged freely across all connected displays while respecting caption-safe bounds.
private final class KeystrokeRepositionPanel: NSPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        let union = MultiDisplayRegionMath.unionFrame(of: NSScreen.screens.map(\.frame))
        let x = min(max(union.minX, frameRect.origin.x), max(union.minX, union.maxX - frameRect.width))
        let y = min(max(union.minY, frameRect.origin.y), max(union.minY, union.maxY - frameRect.height))
        return NSRect(x: x, y: y, width: frameRect.width, height: frameRect.height)
    }
}

/// Non-activating, click-through floating overlay displaying the contrasting
/// 2-second auto-fading keyboard shortcut pop-up live on screen, plus an optional
/// always-on repositionable `⇧ ⌘ 4` sample GUI for choosing the default HUD position.
@MainActor
public final class KeystrokeHUDOverlayController {
    private var panel: NSPanel?
    private var hostingView: NSHostingView<KeystrokeHUDOverlayView>?

    private var repositionPanel: NSPanel?
    private var onRepositionChanged: ((Double, Double, UInt32?) -> Void)?
    private var onRepositionClosed: (() -> Void)?

    private var normalizedX: Double = KeystrokeHUDPlacementMath.defaultNormalizedX
    private var normalizedY: Double = KeystrokeHUDPlacementMath.defaultNormalizedY
    private var displayID: UInt32? = nil
    private var isPinnedForCapture = false

    public init() {}

    public var isRepositionSampleVisible: Bool {
        repositionPanel != nil
    }

    public var windowID: CGWindowID? {
        guard let num = panel?.windowNumber, num > 0 else { return nil }
        return CGWindowID(num)
    }

    public var repositionWindowID: CGWindowID? {
        guard let num = repositionPanel?.windowNumber, num > 0 else { return nil }
        return CGWindowID(num)
    }

    public func setNormalizedPosition(x: Double, y: Double, displayID: UInt32? = nil) {
        normalizedX = min(max(x, 0.0), 1.0)
        normalizedY = min(max(y, 0.0), 1.0)
        self.displayID = displayID
        if let panel {
            positionCaptionSafe(panel: panel, size: panel.frame.size)
        }
    }

    /// Shows an always-on `⇧ ⌘ 4` sample GUI with a 4-way reposition symbol button and a
    /// red-circle white-cross close button at its top-right corner. Dragging via the reposition
    /// symbol button moves the sample anywhere on screen (always keeping clear of the bottom
    /// caption band) and persists the last position & display as the default for subsequent recordings.
    public func showRepositionSample(
        normalizedX: Double,
        normalizedY: Double,
        displayID: UInt32?,
        onPositionChanged: @escaping (Double, Double, UInt32?) -> Void,
        onClose: @escaping () -> Void
    ) {
        dismissRepositionSample(notifyClose: false)
        self.normalizedX = min(max(normalizedX, 0.0), 1.0)
        self.normalizedY = min(max(normalizedY, 0.0), 1.0)
        self.displayID = displayID
        self.onRepositionChanged = onPositionChanged
        self.onRepositionClosed = onClose

        let sampleView = KeystrokeHUDRepositionSampleView(
            tokens: ["⇧", "⌘", "4"],
            onDragDelta: { [weak self] dx, dy in
                self?.moveRepositionSample(deltaX: dx, deltaY: dy)
            },
            onClose: { [weak self] in
                self?.dismissRepositionSample(notifyClose: true)
            }
        )
        let host = NSHostingView(rootView: sampleView)
        let fitting = host.fittingSize
        let size = CGSize(width: max(fitting.width, 220), height: max(fitting.height, 92))

        let newPanel = KeystrokeRepositionPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.level = .statusBar
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        newPanel.hasShadow = true
        newPanel.ignoresMouseEvents = false
        newPanel.sharingType = .none
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        newPanel.contentView = host
        positionCaptionSafe(panel: newPanel, size: size)
        newPanel.orderFrontRegardless()
        self.repositionPanel = newPanel
    }

    public func dismissRepositionSample(notifyClose: Bool = true) {
        let closeCallback = onRepositionClosed
        repositionPanel?.orderOut(nil)
        repositionPanel = nil
        onRepositionChanged = nil
        onRepositionClosed = nil
        if notifyClose {
            closeCallback?()
        }
    }

    private func moveRepositionSample(deltaX: CGFloat, deltaY: CGFloat) {
        guard let samplePanel = repositionPanel else { return }
        let current = samplePanel.frame
        let proposedOrigin = CGPoint(x: current.origin.x + deltaX, y: current.origin.y + deltaY)
        let proposedCenter = CGPoint(
            x: proposedOrigin.x + current.width / 2.0,
            y: proposedOrigin.y + current.height / 2.0
        )
        let targetScreen = NSScreen.screens.first(where: { $0.frame.contains(proposedCenter) })
            ?? samplePanel.screen
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let screenFrame = targetScreen?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        let rawNorm = KeystrokeHUDPlacementMath.normalizedCenterFromAppKit(
            origin: proposedOrigin,
            badgeSize: current.size,
            screenFrame: screenFrame
        )
        // Enforce caption-safe non-overlap so the sample GUI visually stops above the caption band
        let safeOrigin = KeystrokeHUDPlacementMath.captionSafeOriginInAppKit(
            normalizedX: rawNorm.x,
            normalizedY: rawNorm.y,
            badgeSize: current.size,
            screenFrame: screenFrame,
            margin: 12
        )
        samplePanel.setFrameOrigin(safeOrigin)

        let clampedNorm = KeystrokeHUDPlacementMath.normalizedCenterFromAppKit(
            origin: safeOrigin,
            badgeSize: current.size,
            screenFrame: screenFrame
        )
        let targetDisplayID = (targetScreen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
        self.normalizedX = clampedNorm.x
        self.normalizedY = clampedNorm.y
        self.displayID = targetDisplayID
        onRepositionChanged?(clampedNorm.x, clampedNorm.y, targetDisplayID)
    }

    /// Creates the panel and keeps it on screen, practically invisible, while a display is recorded.
    /// The stream can then exclude it by window ID; otherwise the live badge is captured next to the
    /// composited one and every shortcut appears twice in the video.
    public func pinForCapture() {
        isPinnedForCapture = true
        if panel == nil {
            update(tokens: [" "], opacity: 0.02)
        }
        panel?.alphaValue = 0.01
        panel?.orderFrontRegardless()
    }

    public func unpinAfterCapture() {
        isPinnedForCapture = false
        hide()
    }

    public func update(tokens: [String], opacity: Double) {
        guard !tokens.isEmpty, opacity > 0.01 else {
            hide()
            return
        }

        let view = KeystrokeHUDOverlayView(tokens: tokens, opacity: opacity)
        if let panel, let hostingView {
            hostingView.rootView = view
            panel.alphaValue = 1
            let fitting = hostingView.fittingSize
            positionCaptionSafe(panel: panel, size: CGSize(width: max(fitting.width, 120), height: max(fitting.height, 64)))
            if !panel.isVisible {
                panel.orderFrontRegardless()
            }
            return
        }

        let host = NSHostingView(rootView: view)
        let fitting = host.fittingSize
        let size = CGSize(width: max(fitting.width, 120), height: max(fitting.height, 64))

        let newPanel = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.level = .statusBar
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        newPanel.hasShadow = true
        newPanel.ignoresMouseEvents = true
        newPanel.sharingType = .none
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        newPanel.contentView = host
        positionCaptionSafe(panel: newPanel, size: size)
        newPanel.orderFrontRegardless()

        self.hostingView = host
        self.panel = newPanel
    }

    public func hide() {
        if isPinnedForCapture {
            panel?.alphaValue = 0.01
        } else {
            panel?.orderOut(nil)
        }
    }

    private func resolvedTargetScreen() -> NSScreen? {
        if let savedID = displayID,
           let matched = NSScreen.screens.first(where: {
               ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == savedID
           }) {
            return matched
        }
        return NSScreen.main ?? NSScreen.screens.first
    }

    private func positionCaptionSafe(panel: NSPanel, size: CGSize) {
        guard let screen = resolvedTargetScreen() else { return }
        let origin = KeystrokeHUDPlacementMath.captionSafeOriginInAppKit(
            normalizedX: normalizedX,
            normalizedY: normalizedY,
            badgeSize: size,
            screenFrame: screen.frame,
            margin: 16
        )
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
    }
}

/// First-mouse AppKit drag handle for the 4-way Reposition symbol button on the sample HUD
/// so clicking and holding immediately drags the `⇧ ⌘ 4` sample anywhere on screen.
private struct FirstMouseHUDDragHandle: NSViewRepresentable {
    let onDragDelta: (CGFloat, CGFloat) -> Void

    func makeNSView(context: Context) -> FirstMouseHUDDragNSView {
        FirstMouseHUDDragNSView(onDragDelta: onDragDelta)
    }

    func updateNSView(_ nsView: FirstMouseHUDDragNSView, context: Context) {
        nsView.onDragDelta = onDragDelta
    }
}

private final class FirstMouseHUDDragNSView: NSView {
    var onDragDelta: (CGFloat, CGFloat) -> Void
    private var lastScreenPoint: NSPoint?

    init(onDragDelta: @escaping (CGFloat, CGFloat) -> Void) {
        self.onDragDelta = onDragDelta
        super.init(frame: NSRect(x: 0, y: 0, width: 28, height: 28))
        let host = NSHostingView(rootView: KeystrokeHUDRepositionSymbolBadge())
        host.frame = bounds
        host.autoresizingMask = [.width, .height]
        addSubview(host)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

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

private struct KeystrokeHUDRepositionSymbolBadge: View {
    var body: some View {
        ZStack {
            Circle()
                .fill(Color.white)
                .overlay(Circle().stroke(Color.black, lineWidth: 2))
            Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(Color.black)
        }
        .frame(width: 26, height: 26)
        .padding(1)
        .background(Color.clear)
        .help("Click and hold to reposition 2s Keystroke HUD")
    }
}

private struct KeystrokeHUDRepositionSampleView: View {
    let tokens: [String]
    let onDragDelta: (CGFloat, CGFloat) -> Void
    let onClose: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            KeystrokeHUDOverlayView(tokens: tokens, opacity: 1.0)
                .padding(.top, 18)
                .padding(.trailing, 18)

            HStack(spacing: 6) {
                FirstMouseHUDDragHandle(onDragDelta: onDragDelta)
                    .frame(width: 28, height: 28)

                Button(action: onClose) {
                    ZStack {
                        Circle()
                            .fill(Color.red)
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .heavy))
                            .foregroundStyle(Color.white)
                    }
                    .frame(width: 26, height: 26)
                }
                .buttonStyle(.plain)
                .help("Close sample Keystroke HUD (keeps last position)")
            }
            .padding(.top, 2)
            .padding(.trailing, 2)
        }
        .background(Color.clear)
    }
}

private struct KeystrokeHUDOverlayView: View {
    let tokens: [String]
    let opacity: Double

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Array(tokens.enumerated()), id: \.offset) { _, token in
                Text(token)
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(Color.black)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .frame(minWidth: 44)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.white)
                    )
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.black.opacity(0.94))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Color.white, lineWidth: 2)
                )
        )
        .opacity(opacity)
    }
}
