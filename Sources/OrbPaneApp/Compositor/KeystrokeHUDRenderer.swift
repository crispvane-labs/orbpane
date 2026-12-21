import Foundation
import AppKit
import CoreGraphics
import CoreImage

public final class KeystrokeHUDRenderer: @unchecked Sendable {
    private let lock = NSLock()
    private var lastKey: String = ""
    private var lastImage: CIImage?

    public init() {}

    /// Renders a high-contrast monochrome keycap pop-up badge (pure #000000 container
    /// with #FFFFFF border and #FFFFFF keycap chips) for compositing onto video frames.
    public func badgeCIImage(tokens: [String], scaleFactor: CGFloat, opacity: Double) -> CIImage? {
        guard !tokens.isEmpty, opacity > 0.001 else { return nil }
        let cacheKey = "\(tokens.joined(separator: "+"))@\(Int((scaleFactor * 10).rounded()))"

        let baseImage: CIImage?
        lock.lock()
        if cacheKey == lastKey, let cached = lastImage {
            baseImage = cached
            lock.unlock()
        } else {
            lock.unlock()
            if let rendered = renderBaseBadge(tokens: tokens, scaleFactor: scaleFactor) {
                lock.lock()
                lastKey = cacheKey
                lastImage = rendered
                lock.unlock()
                baseImage = rendered
            } else {
                baseImage = nil
            }
        }

        guard let image = baseImage else { return nil }
        if opacity >= 0.999 {
            return image
        }
        return image.applyingFilter("CIColorMatrix", parameters: [
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(opacity))
        ])
    }

    private func renderBaseBadge(tokens: [String], scaleFactor: CGFloat) -> CIImage? {
        let s = max(0.75, scaleFactor)
        let fontSize = 30.0 * s
        let keyPadX = 16.0 * s
        let keyPadY = 10.0 * s
        let keySpacing = 10.0 * s
        let outerPadX = 18.0 * s
        let outerPadY = 14.0 * s

        let font = NSFont.systemFont(ofSize: fontSize, weight: .bold)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.black
        ]

        let tokenSizes: [CGSize] = tokens.map { token in
            let measured = (token as NSString).size(withAttributes: attrs)
            return CGSize(
                width: max(measured.width + keyPadX * 2, 46.0 * s),
                height: measured.height + keyPadY * 2
            )
        }

        let contentWidth = tokenSizes.reduce(0) { $0 + $1.width } + keySpacing * CGFloat(max(0, tokens.count - 1))
        let contentHeight = tokenSizes.map(\.height).max() ?? (50.0 * s)

        let totalWidth = Int(ceil(contentWidth + outerPadX * 2))
        let totalHeight = Int(ceil(contentHeight + outerPadY * 2))

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: totalWidth,
            height: totalHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.clear(CGRect(x: 0, y: 0, width: totalWidth, height: totalHeight))

        // Outer high-contrast pure black pill with crisp white border
        let outerRect = CGRect(x: 2 * s, y: 2 * s, width: CGFloat(totalWidth) - 4 * s, height: CGFloat(totalHeight) - 4 * s)
        let outerPath = CGPath(roundedRect: outerRect, cornerWidth: 16 * s, cornerHeight: 16 * s, transform: nil)
        ctx.addPath(outerPath)
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 0.94))
        ctx.fillPath()
        ctx.addPath(outerPath)
        ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.setLineWidth(2.5 * s)
        ctx.strokePath()

        // Draw each keycap chip (pure white rounded keycap + pure black bold glyph)
        NSGraphicsContext.saveGraphicsState()
        let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.current = nsCtx

        var cursorX = outerPadX
        for (idx, token) in tokens.enumerated() {
            let sz = tokenSizes[idx]
            let chipRect = CGRect(
                x: cursorX,
                y: (CGFloat(totalHeight) - sz.height) / 2.0,
                width: sz.width,
                height: sz.height
            )
            let chipPath = CGPath(roundedRect: chipRect, cornerWidth: 10 * s, cornerHeight: 10 * s, transform: nil)
            ctx.addPath(chipPath)
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            ctx.fillPath()

            let measured = (token as NSString).size(withAttributes: attrs)
            let textOrigin = CGPoint(
                x: chipRect.midX - measured.width / 2.0,
                y: chipRect.midY - measured.height / 2.0
            )
            (token as NSString).draw(at: textOrigin, withAttributes: attrs)
            cursorX += sz.width + keySpacing
        }

        NSGraphicsContext.restoreGraphicsState()

        guard let cgImage = ctx.makeImage() else { return nil }
        return CIImage(cgImage: cgImage)
    }
}
