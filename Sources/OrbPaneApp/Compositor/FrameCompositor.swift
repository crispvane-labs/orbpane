import Foundation
import CoreGraphics
import CoreImage
import CoreVideo
import OrbPaneCore

public struct UncheckedCIImageBox: @unchecked Sendable {
    public let image: CIImage
    public init(_ image: CIImage) { self.image = image }
}

public struct CompositorFrameState: Sendable {
    public let virtualPointerEnabled: Bool
    public let virtualPointerScale: Double
    public let virtualPointerColorHex: String
    public let virtualPointerOutlineColorHex: String
    public let virtualPointerClickRingColorHex: String
    public let normalizedPointerTopLeft: CGPoint?
    public let isMousePressed: Bool
    public let activeClickRings: [ActiveClickRing]
    public let keystrokeHUDTokens: [String]
    public let keystrokeHUDOpacity: Double
    public let keystrokeHUDNormalizedX: Double
    public let keystrokeHUDNormalizedY: Double
    public let keystrokeHUDScale: Double
    public let pipEnabled: Bool
    public let pipNormalizedRect: NormalizedPiPRect
    public let pipIsCustomPositioned: Bool
    public let pipImageBox: UncheckedCIImageBox?

    public init(
        virtualPointerEnabled: Bool,
        virtualPointerScale: Double,
        virtualPointerColorHex: String,
        virtualPointerOutlineColorHex: String = NoteFontColorPresets.autoContrastToken,
        virtualPointerClickRingColorHex: String = "#FF3B30",
        normalizedPointerTopLeft: CGPoint?,
        isMousePressed: Bool,
        activeClickRings: [ActiveClickRing] = [],
        keystrokeHUDTokens: [String] = [],
        keystrokeHUDOpacity: Double = 0.0,
        keystrokeHUDNormalizedX: Double = KeystrokeHUDPlacementMath.defaultNormalizedX,
        keystrokeHUDNormalizedY: Double = KeystrokeHUDPlacementMath.defaultNormalizedY,
        keystrokeHUDScale: Double = 1.0,
        pipEnabled: Bool = false,
        pipNormalizedRect: NormalizedPiPRect = NormalizedPiPRect(x: 0.78, y: 0.72, width: 0.18, height: 0.24),
        pipIsCustomPositioned: Bool = false,
        pipImageBox: UncheckedCIImageBox? = nil
    ) {
        self.virtualPointerEnabled = virtualPointerEnabled
        self.virtualPointerScale = virtualPointerScale
        self.virtualPointerColorHex = virtualPointerColorHex
        self.virtualPointerOutlineColorHex = virtualPointerOutlineColorHex
        self.virtualPointerClickRingColorHex = virtualPointerClickRingColorHex
        self.normalizedPointerTopLeft = normalizedPointerTopLeft
        self.isMousePressed = isMousePressed
        self.activeClickRings = activeClickRings
        self.keystrokeHUDTokens = keystrokeHUDTokens
        self.keystrokeHUDOpacity = keystrokeHUDOpacity
        self.keystrokeHUDNormalizedX = keystrokeHUDNormalizedX
        self.keystrokeHUDNormalizedY = keystrokeHUDNormalizedY
        self.keystrokeHUDScale = keystrokeHUDScale
        self.pipEnabled = pipEnabled
        self.pipNormalizedRect = pipNormalizedRect
        self.pipIsCustomPositioned = pipIsCustomPositioned
        self.pipImageBox = pipImageBox
    }
}

public final class FrameCompositor: @unchecked Sendable {
    private let ciContext: CIContext
    private let cursorRenderer: VirtualCursorRenderer
    private let keystrokeRenderer: KeystrokeHUDRenderer
    private let targetSize: CGSize

    public init(
        targetSize: CGSize,
        cursorRenderer: VirtualCursorRenderer = VirtualCursorRenderer(),
        keystrokeRenderer: KeystrokeHUDRenderer = KeystrokeHUDRenderer()
    ) {
        self.ciContext = CIContext(options: [
            .useSoftwareRenderer: false,
            .cacheIntermediates: false
        ])
        self.cursorRenderer = cursorRenderer
        self.keystrokeRenderer = keystrokeRenderer
        self.targetSize = targetSize
    }

    /// Composites the source screen pixel buffer + app-level virtual pointer into a target pixel buffer
    /// matching the selected YouTube output resolution (4K / 1080p / 720p).
    public func render(
        sourcePixelBuffer: CVPixelBuffer,
        into destinationPool: CVPixelBufferPool,
        state: CompositorFrameState
    ) -> CVPixelBuffer? {
        var outBuffer: CVPixelBuffer?
        let status = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, destinationPool, &outBuffer)
        guard status == kCVReturnSuccess, let destination = outBuffer else {
            return nil
        }

        let targetBounds = CGRect(origin: .zero, size: targetSize)
        var composed = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 1))
            .cropped(to: targetBounds)

        let sourceImage = CIImage(cvPixelBuffer: sourcePixelBuffer)
        let sourceExtent = sourceImage.extent
        let fitRect = CaptureRegionMath.aspectFitRect(sourceSize: sourceExtent.size, into: targetSize)

        let scaleX = fitRect.width / max(sourceExtent.width, 1)
        let scaleY = fitRect.height / max(sourceExtent.height, 1)
        let scaledSource = sourceImage
            .transformed(by: CGAffineTransform(translationX: -sourceExtent.origin.x, y: -sourceExtent.origin.y))
            .transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
            .transformed(by: CGAffineTransform(translationX: fitRect.origin.x, y: fitRect.origin.y))

        composed = scaledSource.composited(over: composed)

        if state.pipEnabled, let pipCI = state.pipImageBox?.image {
            let margin = max(16, targetSize.height * 0.025)
            let topLeftBounded = PiPGeometryMath.boundedFrame(
                in: targetSize,
                normalized: state.pipNormalizedRect,
                isCustomPositioned: state.pipIsCustomPositioned,
                margin: margin,
                minSide: max(100, targetSize.height * 0.12)
            )
            let pipSide = min(topLeftBounded.width, topLeftBounded.height)
            let ciOriginX = topLeftBounded.origin.x
            let ciOriginY = max(0, targetSize.height - topLeftBounded.origin.y - pipSide)
            let pipExtent = pipCI.extent
            let pScaleX = pipSide / max(pipExtent.width, 1)
            let pScaleY = pipSide / max(pipExtent.height, 1)
            let positionedPiP = pipCI
                .transformed(by: CGAffineTransform(translationX: -pipExtent.origin.x, y: -pipExtent.origin.y))
                .transformed(by: CGAffineTransform(scaleX: pScaleX, y: pScaleY))
                .transformed(by: CGAffineTransform(translationX: ciOriginX, y: ciOriginY))
            composed = positionedPiP.composited(over: composed).cropped(to: targetBounds)
        }

        // Composite expanding 2 cm left-click rings (2.0 s duration) anchored at each click's pointer tip
        if !state.activeClickRings.isEmpty {
            let resolutionFactor = max(0.65, targetSize.height / 1080.0)
            let ringLineWidth = max(3.0, 4.5 * resolutionFactor)
            for ring in state.activeClickRings {
                let radiusPx = ring.radiusPixels(forVideoHeight: targetSize.height)
                if let ringCI = cursorRenderer.clickRingCIImage(
                    radius: radiusPx,
                    colorHex: state.virtualPointerClickRingColorHex,
                    opacity: ring.opacity,
                    lineWidth: ringLineWidth
                ) {
                    let clickInFit = CGPoint(
                        x: fitRect.origin.x + ring.normalizedTopLeft.x * fitRect.width,
                        y: fitRect.origin.y + (1.0 - ring.normalizedTopLeft.y) * fitRect.height
                    )
                    let ringSize = ringCI.extent.size
                    let translatedRing = ringCI.transformed(
                        by: CGAffineTransform(
                            translationX: clickInFit.x - ringSize.width / 2.0,
                            y: clickInFit.y - ringSize.height / 2.0
                        )
                    )
                    composed = translatedRing.composited(over: composed).cropped(to: targetBounds)
                }
            }
        }

        if state.virtualPointerEnabled,
           let normPoint = state.normalizedPointerTopLeft {
            // Scale pointer relative to 1080p baseline so 4K & 720p look proportional
            let resolutionFactor = Double(targetSize.height / 1080.0)
            let style = VirtualPointerStyle(
                scale: state.virtualPointerScale * max(0.65, resolutionFactor),
                colorHex: state.virtualPointerColorHex,
                outlineColorHex: state.virtualPointerOutlineColorHex,
                isPressed: state.isMousePressed
            )
            if let cursor = cursorRenderer.cursorCIImage(for: style) {
                let pointerInFit = CGPoint(
                    x: fitRect.origin.x + normPoint.x * fitRect.width,
                    y: fitRect.origin.y + (1.0 - normPoint.y) * fitRect.height
                )
                let translatedCursor = cursor.image.transformed(
                    by: CGAffineTransform(
                        translationX: pointerInFit.x - cursor.hotspotOffsetFromBottomLeft.x,
                        y: pointerInFit.y - cursor.hotspotOffsetFromBottomLeft.y
                    )
                )
                composed = translatedCursor.composited(over: composed).cropped(to: targetBounds)
            }
        }

        if !state.keystrokeHUDTokens.isEmpty, state.keystrokeHUDOpacity > 0.01 {
            let baseScale = max(0.7, targetSize.height / 1080.0)
            let hudScale = baseScale * CGFloat(min(max(state.keystrokeHUDScale, 0.6), 2.5))
            if let badge = keystrokeRenderer.badgeCIImage(
                tokens: state.keystrokeHUDTokens,
                scaleFactor: hudScale,
                opacity: state.keystrokeHUDOpacity
            ) {
                let badgeSize = badge.extent.size
                let origin = KeystrokeHUDPlacementMath.captionSafeOriginInCoreImage(
                    normalizedX: state.keystrokeHUDNormalizedX,
                    normalizedY: state.keystrokeHUDNormalizedY,
                    badgeSize: badgeSize,
                    canvasSize: targetSize,
                    margin: 16.0 * baseScale
                )
                let positioned = badge.transformed(by: CGAffineTransform(translationX: origin.x, y: origin.y))
                composed = positioned.composited(over: composed).cropped(to: targetBounds)
            }
        }

        ciContext.render(composed, to: destination, bounds: targetBounds, colorSpace: CGColorSpaceCreateDeviceRGB())
        return destination
    }
}
