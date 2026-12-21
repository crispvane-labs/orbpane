import Foundation
import CoreGraphics
import CoreImage
import CoreVideo
import OrbPaneCore

public struct CompositorFrameState: Sendable {
    public let virtualPointerEnabled: Bool
    public let virtualPointerScale: Double
    public let virtualPointerColorHex: String
    public let normalizedPointerTopLeft: CGPoint?
    public let isMousePressed: Bool

    public init(
        virtualPointerEnabled: Bool,
        virtualPointerScale: Double,
        virtualPointerColorHex: String,
        normalizedPointerTopLeft: CGPoint?,
        isMousePressed: Bool
    ) {
        self.virtualPointerEnabled = virtualPointerEnabled
        self.virtualPointerScale = virtualPointerScale
        self.virtualPointerColorHex = virtualPointerColorHex
        self.normalizedPointerTopLeft = normalizedPointerTopLeft
        self.isMousePressed = isMousePressed
    }
}

public final class FrameCompositor: @unchecked Sendable {
    private let ciContext: CIContext
    private let cursorRenderer: VirtualCursorRenderer
    private let targetSize: CGSize

    public init(targetSize: CGSize, cursorRenderer: VirtualCursorRenderer = VirtualCursorRenderer()) {
        self.ciContext = CIContext(options: [
            .useSoftwareRenderer: false,
            .cacheIntermediates: false
        ])
        self.cursorRenderer = cursorRenderer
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

        if state.virtualPointerEnabled,
           let normPoint = state.normalizedPointerTopLeft {
            // Scale pointer relative to 1080p baseline so 4K & 720p look proportional
            let resolutionFactor = Double(targetSize.height / 1080.0)
            let style = VirtualPointerStyle(
                scale: state.virtualPointerScale * max(0.65, resolutionFactor),
                colorHex: state.virtualPointerColorHex,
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

        ciContext.render(composed, to: destination, bounds: targetBounds, colorSpace: CGColorSpaceCreateDeviceRGB())
        return destination
    }
}
