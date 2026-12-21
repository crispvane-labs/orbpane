import AppKit
import SwiftUI
import OrbPaneCore

/// Live floating, draggable, resizable Picture-in-Picture webcam bubble window.
/// Excluded from raw ScreenCaptureKit capture and composited cleanly at full resolution
/// into the recorded video at its exact live normalized coordinates.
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
        let initialFrame = PiPGeometryMath.appKitScreenRect(normalized: normalized, screenFrame: screenFrame)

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
        newPanel.maxSize = NSSize(width: 640, height: 640)
        newPanel.aspectRatio = NSSize(width: 1, height: 1)
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        newPanel.delegate = self

        let rootView = PiPBubbleOverlayView(pipEngine: pipEngine, settingsStore: settingsStore)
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
        let rect = PiPGeometryMath.appKitScreenRect(normalized: normalized, screenFrame: screenFrame)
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
        let screenFrame = (panel.screen ?? NSScreen.main ?? NSScreen.screens.first)?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let normalized = PiPGeometryMath.normalizedRect(fromAppKitWindowFrame: panel.frame, screenFrame: screenFrame)
        onGeometryChanged?(normalized)
    }
}

private struct PiPBubbleOverlayView: View {
    @ObservedObject var pipEngine: WebcamPiPEngine
    @ObservedObject var settingsStore: AppSettingsStore

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if let cgImage = pipEngine.previewImage {
                    Image(decorative: cgImage, scale: 1.0)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                } else {
                    ZStack {
                        if settingsStore.settings.pipShape == .circle {
                            Circle()
                                .fill(Color.black.opacity(0.85))
                                .overlay(Circle().stroke(Color.white, lineWidth: 2))
                        } else {
                            RoundedRectangle(cornerRadius: geo.size.width * 0.16, style: .continuous)
                                .fill(Color.black.opacity(0.85))
                                .overlay(
                                    RoundedRectangle(cornerRadius: geo.size.width * 0.16, style: .continuous)
                                        .stroke(Color.white, lineWidth: 2)
                                )
                        }
                        Text("Camera Starting…")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(Color.white)
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }
}
