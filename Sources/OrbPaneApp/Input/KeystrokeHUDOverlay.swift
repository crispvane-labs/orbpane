import AppKit
import SwiftUI

/// Non-activating, click-through floating overlay displaying the contrasting
/// 2-second auto-fading keyboard shortcut pop-up live on screen.
@MainActor
public final class KeystrokeHUDOverlayController {
    private var panel: NSPanel?
    private var hostingView: NSHostingView<KeystrokeHUDOverlayView>?

    public init() {}

    public func update(tokens: [String], opacity: Double) {
        guard !tokens.isEmpty, opacity > 0.01 else {
            hide()
            return
        }

        let view = KeystrokeHUDOverlayView(tokens: tokens, opacity: opacity)
        if let panel, let hostingView {
            hostingView.rootView = view
            let fitting = hostingView.fittingSize
            positionBottomCenter(panel: panel, size: CGSize(width: max(fitting.width, 120), height: max(fitting.height, 64)))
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
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        newPanel.contentView = host
        positionBottomCenter(panel: newPanel, size: size)
        newPanel.orderFrontRegardless()

        self.hostingView = host
        self.panel = newPanel
    }

    public func hide() {
        panel?.orderOut(nil)
    }

    private func positionBottomCenter(panel: NSPanel, size: CGSize) {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let frame = screen.visibleFrame
        let x = frame.midX - size.width / 2.0
        let y = frame.minY + 48.0
        panel.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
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
