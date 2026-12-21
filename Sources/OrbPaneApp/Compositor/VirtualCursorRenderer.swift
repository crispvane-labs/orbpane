import Foundation
import CoreGraphics
import CoreImage
import OrbPaneCore

public struct VirtualPointerStyle: Equatable, Hashable, Sendable {
    public let scale: Double
    public let colorHex: String
    public let outlineColorHex: String
    public let isPressed: Bool

    public init(
        scale: Double,
        colorHex: String,
        outlineColorHex: String = NoteFontColorPresets.autoContrastToken,
        isPressed: Bool = false
    ) {
        self.scale = min(max(scale, 1.0), 4.0)
        self.colorHex = colorHex
        self.outlineColorHex = outlineColorHex
        self.isPressed = isPressed
    }
}

public final class VirtualCursorRenderer: @unchecked Sendable {
    private let lock = NSLock()
    private var cache: [VirtualPointerStyle: (image: CIImage, hotspotOffsetFromBottomLeft: CGPoint)] = [:]

    public init() {}

    /// Renders a crisp, high-contrast vector arrow cursor image (plus optional click ring when pressed)
    /// without mutating any macOS OS-level cursor settings.
    public func cursorCIImage(for style: VirtualPointerStyle) -> (image: CIImage, hotspotOffsetFromBottomLeft: CGPoint)? {
        lock.lock()
        if let cached = cache[style] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        guard let rendered = renderCursor(style: style) else { return nil }

        lock.lock()
        if cache.count > 32 {
            cache.removeAll()
        }
        cache[style] = rendered
        lock.unlock()
        return rendered
    }

    public func cursorCGImage(for style: VirtualPointerStyle) -> CGImage? {
        renderCursorCGImage(style: style)?.image
    }

    private func renderCursor(style: VirtualPointerStyle) -> (image: CIImage, hotspotOffsetFromBottomLeft: CGPoint)? {
        guard let result = renderCursorCGImage(style: style) else { return nil }
        let ci = CIImage(cgImage: result.image)
        return (ci, result.hotspotOffsetFromBottomLeft)
    }

    private func renderCursorCGImage(style: VirtualPointerStyle) -> (image: CGImage, hotspotOffsetFromBottomLeft: CGPoint)? {
        let baseSize: CGFloat = 44.0
        let scale = CGFloat(style.scale)
        let canvasDim = Int(ceil(baseSize * scale * 2.0))
        let width = max(canvasDim, 48)
        let height = max(canvasDim, 48)

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.clear(CGRect(x: 0, y: 0, width: width, height: height))

        let fillRGBA = RGBAColor(hex: style.colorHex) ?? RGBAColor(r: 0, g: 0, b: 0)
        let outlineRGBA: RGBAColor
        if style.outlineColorHex.uppercased() == NoteFontColorPresets.autoContrastToken {
            outlineRGBA = fillRGBA.contrastingOutline
        } else {
            outlineRGBA = RGBAColor(hex: style.outlineColorHex) ?? fillRGBA.contrastingOutline
        }

        // Hotspot (arrow tip) sits near top-left with room for click ring
        let tipX = CGFloat(width) * 0.34
        let tipY = CGFloat(height) * 0.68

        if style.isPressed {
            let ringRadius = 15.0 * scale
            let ringRect = CGRect(
                x: tipX - ringRadius,
                y: tipY - ringRadius,
                width: ringRadius * 2,
                height: ringRadius * 2
            )
            ctx.setStrokeColor(fillRGBA.cgColor)
            ctx.setLineWidth(3.0 * scale)
            ctx.strokeEllipse(in: ringRect)

            ctx.setStrokeColor(outlineRGBA.cgColor)
            ctx.setLineWidth(1.2 * scale)
            ctx.strokeEllipse(in: ringRect.insetBy(dx: -1.8 * scale, dy: -1.8 * scale))
        }

        // Standard arrow polygon relative to tip (0,0) pointing up-left in CoreGraphics (Y-up)
        let points: [CGPoint] = [
            CGPoint(x: 0, y: 0),
            CGPoint(x: 0, y: -24),
            CGPoint(x: 6.2, y: -18.2),
            CGPoint(x: 10.6, y: -27.5),
            CGPoint(x: 14.5, y: -25.6),
            CGPoint(x: 10.1, y: -16.4),
            CGPoint(x: 17.5, y: -16.4)
        ]

        let path = CGMutablePath()
        for (index, pt) in points.enumerated() {
            let scaled = CGPoint(x: tipX + pt.x * scale, y: tipY + pt.y * scale)
            if index == 0 {
                path.move(to: scaled)
            } else {
                path.addLine(to: scaled)
            }
        }
        path.closeSubpath()

        ctx.addPath(path)
        ctx.setFillColor(fillRGBA.cgColor)
        ctx.fillPath()

        ctx.addPath(path)
        ctx.setStrokeColor(outlineRGBA.cgColor)
        ctx.setLineWidth(max(2.0, 1.8 * scale))
        ctx.setLineJoin(.round)
        ctx.strokePath()

        guard let cgImage = ctx.makeImage() else { return nil }
        return (cgImage, CGPoint(x: tipX, y: tipY))
    }

    /// Renders an expanding anti-aliased left-click ring centered in its image bounds.
    public func clickRingCIImage(
        radius: CGFloat,
        colorHex: String,
        opacity: Double,
        lineWidth: CGFloat
    ) -> CIImage? {
        guard radius >= 2.0, opacity > 0.01 else { return nil }
        let pad = ceil(lineWidth * 2.0 + 4.0)
        let dim = Int(ceil((radius + pad) * 2.0))
        guard dim > 4, dim <= 2048 else { return nil }

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: dim,
            height: dim,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.clear(CGRect(x: 0, y: 0, width: dim, height: dim))

        let center = CGFloat(dim) / 2.0
        let ringRect = CGRect(
            x: center - radius,
            y: center - radius,
            width: radius * 2.0,
            height: radius * 2.0
        )

        let baseColor = RGBAColor(hex: colorHex) ?? RGBAColor(r: 1.0, g: 0.23, b: 0.19)
        let ringColor = RGBAColor(r: baseColor.r, g: baseColor.g, b: baseColor.b, a: opacity)
        let contrast = baseColor.contrastingOutline
        let haloColor = RGBAColor(r: contrast.r, g: contrast.g, b: contrast.b, a: opacity * 0.7)

        // Subtle contrasting outer halo so the click ring pops on both light and dark screens
        ctx.setStrokeColor(haloColor.cgColor)
        ctx.setLineWidth(lineWidth + 2.5)
        ctx.strokeEllipse(in: ringRect)

        // Primary colored click ring
        ctx.setStrokeColor(ringColor.cgColor)
        ctx.setLineWidth(lineWidth)
        ctx.strokeEllipse(in: ringRect)

        guard let cgImage = ctx.makeImage() else { return nil }
        return CIImage(cgImage: cgImage)
    }
}
