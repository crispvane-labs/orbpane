import AppKit
import SwiftUI
import OrbPaneCore

@MainActor
public final class RegionSelectionOverlayController {
    private var panel: NSPanel?

    public init() {}

    public func present(
        initialNormalized: NormalizedRegionRect,
        onConfirm: @escaping (NormalizedRegionRect) -> Void,
        onCancel: @escaping () -> Void
    ) {
        dismiss()
        guard let screen = NSScreen.main ?? NSScreen.screens.first else {
            onCancel()
            return
        }

        let displayFrame = screen.frame
        let initialTopLeft = CaptureRegionMath.sourceRect(from: initialNormalized, displaySize: displayFrame.size)
        let appKitY = displayFrame.origin.y + (displayFrame.height - initialTopLeft.origin.y - initialTopLeft.height)
        let initialGlobal = NSRect(
            x: displayFrame.origin.x + initialTopLeft.origin.x,
            y: appKitY,
            width: max(initialTopLeft.width, 260),
            height: max(initialTopLeft.height, 180)
        )

        let overlayPanel = NSPanel(
            contentRect: initialGlobal,
            styleMask: [.borderless, .resizable, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        overlayPanel.level = .floating
        overlayPanel.isOpaque = false
        overlayPanel.backgroundColor = .clear
        overlayPanel.hasShadow = false
        overlayPanel.isMovableByWindowBackground = true
        overlayPanel.minSize = NSSize(width: 240, height: 140)
        overlayPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let rootView = RegionFrameOverlayView(
            onConfirm: { [weak self, weak overlayPanel] in
                guard let overlayPanel else { return }
                let localRect = CaptureRegionMath.appKitToDisplayLocalRect(overlayPanel.frame, displayFrame: displayFrame)
                let normalized = CaptureRegionMath.normalizedRect(from: localRect, displaySize: displayFrame.size)
                self?.dismiss()
                onConfirm(normalized)
            },
            onCancel: { [weak self] in
                self?.dismiss()
                onCancel()
            }
        )

        overlayPanel.contentView = NSHostingView(rootView: rootView)
        overlayPanel.makeKeyAndOrderFront(nil)
        self.panel = overlayPanel
    }

    public func dismiss() {
        panel?.orderOut(nil)
        panel = nil
    }
}

private struct RegionFrameOverlayView: View {
    @Environment(\.colorScheme) private var colorScheme
    let onConfirm: () -> Void
    let onCancel: () -> Void

    var body: some View {
        let palette = MonochromePalette.forColorScheme(colorScheme)

        GeometryReader { geo in
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        palette.borderColor,
                        style: StrokeStyle(lineWidth: 3, dash: [10, 6])
                    )
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(palette.windowBackground.opacity(0.08))
                    )

                VStack(spacing: 10) {
                    Text("Drag or resize edges to set Custom Region")
                        .font(.system(size: 13, weight: .bold))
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

                    Text("\(Int(geo.size.width)) × \(Int(geo.size.height)) pt")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(palette.primaryText)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(palette.windowBackground)
                        )

                    HStack(spacing: 10) {
                        MonochromeButton("Confirm Region", isActive: true, action: onConfirm)
                        MonochromeButton("Cancel", isActive: false, action: onCancel)
                    }
                }
            }
        }
    }
}
