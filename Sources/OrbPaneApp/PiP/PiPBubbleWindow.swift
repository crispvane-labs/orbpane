import AppKit
import SwiftUI
import OrbPaneCore

/// Live floating, draggable, resizable Picture-in-Picture webcam bubble window for
/// Full Screen and App Window modes. Can be dragged freely across the current screen
/// or any other connected display, and is excluded from raw SCStream capture so UI
/// chrome (red close X, resize handle) is never captured into the recorded video.
@MainActor
public final class PiPBubbleWindowController: NSObject, NSWindowDelegate {
    private var panel: NSPanel?
    private var onGeometryChanged: ((NormalizedPiPRect) -> Void)?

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
        onGeometryChanged: @escaping (NormalizedPiPRect) -> Void
    ) {
        self.onGeometryChanged = onGeometryChanged
        if let existing = panel {
            existing.orderFrontRegardless()
            return
        }

        let screenFrame = (NSScreen.main ?? NSScreen.screens.first)?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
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
        let initialFrame = NSRect(
            x: screenFrame.origin.x + bounded.origin.x,
            y: appKitY,
            width: bounded.width,
            height: bounded.height
        )

        let newPanel = NSPanel(
            contentRect: initialFrame,
            styleMask: [.borderless, .resizable, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.level = .floating
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        newPanel.hasShadow = true
        newPanel.isMovableByWindowBackground = true
        newPanel.minSize = NSSize(width: 120, height: 120)
        newPanel.maxSize = NSSize(width: 600, height: 600)
        newPanel.aspectRatio = NSSize(width: 1, height: 1)
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        newPanel.delegate = self

        let rootView = PiPBubbleOverlayView(
            pipEngine: pipEngine,
            settingsStore: settingsStore,
            onClose: { [weak self] in
                settingsStore.settings.pipEnabled = false
                self?.hide()
            }
        )
        newPanel.contentView = NSHostingView(rootView: rootView)
        newPanel.orderFrontRegardless()
        self.panel = newPanel
    }

    public func hide() {
        panel?.orderOut(nil)
    }

    public func resetFrame(to normalized: NormalizedPiPRect) {
        guard let panel else { return }
        let screenFrame = (panel.screen ?? NSScreen.main ?? NSScreen.screens.first)?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let bounded = PiPGeometryMath.boundedFrame(
            in: screenFrame.size,
            normalized: normalized,
            isCustomPositioned: false,
            margin: 20,
            minSide: 140
        )
        let appKitY = screenFrame.origin.y + max(0, screenFrame.height - bounded.origin.y - bounded.height)
        let rect = NSRect(x: screenFrame.origin.x + bounded.origin.x, y: appKitY, width: bounded.width, height: bounded.height)
        panel.setFrame(rect, display: true)
    }

    public func windowDidMove(_ notification: Notification) {
        publishGeometry()
    }

    public func windowDidResize(_ notification: Notification) {
        publishGeometry()
    }

    private func publishGeometry() {
        guard let panel else { return }
        // Uses the current display the bubble was dragged onto (supports multi-display setups!)
        let screenFrame = (panel.screen ?? NSScreen.main ?? NSScreen.screens.first)?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let normalized = PiPGeometryMath.normalizedRect(fromAppKitWindowFrame: panel.frame, screenFrame: screenFrame)
        onGeometryChanged?(normalized)
    }
}

private struct PiPBubbleOverlayView: View {
    @ObservedObject var pipEngine: WebcamPiPEngine
    @ObservedObject var settingsStore: AppSettingsStore
    let onClose: () -> Void

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            ZStack {
                // Nearly-invisible 1% hit surface so Transparent Person-Only mode stays draggable anywhere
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
        }
    }
}
