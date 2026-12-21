import Foundation
import CoreGraphics

public enum PiPSolidColorPresets {
    public static let all: [NamedColorPreset] = [
        NamedColorPreset(name: "Black", hex: "#000000"),
        NamedColorPreset(name: "White", hex: "#FFFFFF"),
        NamedColorPreset(name: "Blue", hex: "#007AFF"),
        NamedColorPreset(name: "Navy", hex: "#1D3557"),
        NamedColorPreset(name: "Green", hex: "#2A9D8F"),
        NamedColorPreset(name: "Red", hex: "#E63946"),
        NamedColorPreset(name: "Charcoal", hex: "#222222"),
        NamedColorPreset(name: "Yellow", hex: "#FFB703")
    ]
}

public struct NormalizedPiPRect: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        let clampedW = min(max(width, 0.08), 0.60)
        let clampedH = min(max(height, 0.08), 0.60)
        self.width = clampedW
        self.height = clampedH
        self.x = min(max(x, 0.0), 1.0 - clampedW)
        self.y = min(max(y, 0.0), 1.0 - clampedH)
    }
}

public enum PiPGeometryMath {
    /// Converts a top-left-origin normalized PiP rect into CoreImage bottom-left pixel rect
    /// inside a target video frame (e.g. 3840x2160, 1920x1080, 1280x720).
    public static func coreImageRect(
        normalized: NormalizedPiPRect,
        videoSize: CGSize
    ) -> CGRect {
        let w = (normalized.width * videoSize.width).rounded()
        let h = (normalized.height * videoSize.height).rounded()
        let x = (normalized.x * videoSize.width).rounded()
        let yFromTop = (normalized.y * videoSize.height).rounded()
        let yFromBottom = max(0, videoSize.height - yFromTop - h)
        return CGRect(x: x, y: yFromBottom, width: w, height: h)
    }

    /// Converts a top-left-origin normalized PiP rect into an AppKit global bottom-left NSRect
    /// on the given screen frame.
    public static func appKitScreenRect(
        normalized: NormalizedPiPRect,
        screenFrame: CGRect,
        minSize: CGFloat = 120
    ) -> CGRect {
        let w = max(minSize, (normalized.width * screenFrame.width).rounded())
        let h = max(minSize, (normalized.height * screenFrame.height).rounded())
        let x = screenFrame.origin.x + (normalized.x * screenFrame.width).rounded()
        let topOffset = (normalized.y * screenFrame.height).rounded()
        let y = screenFrame.origin.y + max(0, screenFrame.height - topOffset - h)
        return CGRect(x: x, y: y, width: w, height: h)
    }

    /// Converts an AppKit global bottom-left window frame back into a clamped top-left-origin
    /// normalized PiP rect relative to `screenFrame`.
    public static func normalizedRect(
        fromAppKitWindowFrame windowFrame: CGRect,
        screenFrame: CGRect
    ) -> NormalizedPiPRect {
        guard screenFrame.width > 0, screenFrame.height > 0 else {
            return NormalizedPiPRect(x: 0.78, y: 0.72, width: 0.18, height: 0.24)
        }
        let x = (windowFrame.origin.x - screenFrame.origin.x) / screenFrame.width
        let topOffset = (screenFrame.origin.y + screenFrame.height) - (windowFrame.origin.y + windowFrame.height)
        let y = topOffset / screenFrame.height
        let w = windowFrame.width / screenFrame.width
        let h = windowFrame.height / screenFrame.height
        return NormalizedPiPRect(x: x, y: y, width: w, height: h)
    }

    /// Computes the live pixel/point frame of the PiP bubble strictly bounded INSIDE any
    /// capture container (Custom Region box, App Window frame, or Full Screen display).
    /// - When `isCustomPositioned == false`, automatically anchors to the bottom-right corner
    ///   with `margin` inset and dynamically repositions as `containerSize` resizes.
    /// - When `isCustomPositioned == true`, preserves the user's relative position while
    ///   strictly clamping so the PiP bubble can NEVER be placed outside `containerSize`.
    public static func boundedFrame(
        in containerSize: CGSize,
        normalized: NormalizedPiPRect,
        isCustomPositioned: Bool,
        margin: CGFloat = 16,
        minSide: CGFloat = 88
    ) -> CGRect {
        let maxAllowedSide = max(minSide, min(containerSize.width, containerSize.height) - margin * 2.0)
        let desiredSide = min(normalized.width * containerSize.width, normalized.height * containerSize.height)
        let side = min(max(desiredSide, minSide), maxAllowedSide)

        if !isCustomPositioned {
            let x = max(0, containerSize.width - side - margin)
            let y = max(0, containerSize.height - side - margin)
            return CGRect(x: x, y: y, width: side, height: side)
        }

        let rawX = normalized.x * containerSize.width
        let rawY = normalized.y * containerSize.height
        let clampedX = min(max(0, rawX), max(0, containerSize.width - side))
        let clampedY = min(max(0, rawY), max(0, containerSize.height - side))
        return CGRect(x: clampedX, y: clampedY, width: side, height: side)
    }

    /// Clamps a dragged top-left point strictly inside `containerSize` for a bubble of `side`.
    public static func clampedOrigin(
        proposedX: CGFloat,
        proposedY: CGFloat,
        bubbleSide: CGFloat,
        containerSize: CGSize
    ) -> CGPoint {
        CGPoint(
            x: min(max(0, proposedX), max(0, containerSize.width - bubbleSide)),
            y: min(max(0, proposedY), max(0, containerSize.height - bubbleSide))
        )
    }
}
