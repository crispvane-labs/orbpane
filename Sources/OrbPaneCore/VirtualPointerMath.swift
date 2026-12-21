import Foundation
import CoreGraphics

public struct RGBAColor: Equatable, Hashable, Sendable {
    public let r: Double
    public let g: Double
    public let b: Double
    public let a: Double

    public init(r: Double, g: Double, b: Double, a: Double = 1.0) {
        self.r = min(max(r, 0.0), 1.0)
        self.g = min(max(g, 0.0), 1.0)
        self.b = min(max(b, 0.0), 1.0)
        self.a = min(max(a, 0.0), 1.0)
    }

    public init?(hex: String) {
        var cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("#") {
            cleaned.removeFirst()
        }
        guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else {
            return nil
        }
        self.r = Double((value & 0xFF0000) >> 16) / 255.0
        self.g = Double((value & 0x00FF00) >> 8) / 255.0
        self.b = Double(value & 0x0000FF) / 255.0
        self.a = 1.0
    }

    public var hexString: String {
        let ri = Int((r * 255.0).rounded())
        let gi = Int((g * 255.0).rounded())
        let bi = Int((b * 255.0).rounded())
        return String(format: "#%02X%02X%02X", ri, gi, bi)
    }

    public var cgColor: CGColor {
        CGColor(red: r, green: g, blue: b, alpha: a)
    }

    /// Relative luminance (WCAG 2.1) used to select a pure high-contrast outline color.
    public var relativeLuminance: Double {
        func linearize(_ c: Double) -> Double {
            c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linearize(r) + 0.7152 * linearize(g) + 0.0722 * linearize(b)
    }

    /// Returns pure black outline for light fills and pure white outline for dark fills.
    public var contrastingOutline: RGBAColor {
        relativeLuminance > 0.45 ? RGBAColor(r: 0, g: 0, b: 0) : RGBAColor(r: 1, g: 1, b: 1)
    }
}

public struct NamedColorPreset: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let hex: String

    public init(name: String, hex: String) {
        self.id = hex
        self.name = name
        self.hex = hex
    }
}

public enum ColorPresets {
    public static let virtualPointer: [NamedColorPreset] = [
        NamedColorPreset(name: "Black", hex: "#000000"),
        NamedColorPreset(name: "White", hex: "#FFFFFF"),
        NamedColorPreset(name: "Yellow", hex: "#FFD60A"),
        NamedColorPreset(name: "Red", hex: "#FF3B30"),
        NamedColorPreset(name: "Blue", hex: "#007AFF"),
        NamedColorPreset(name: "Green", hex: "#34C759"),
        NamedColorPreset(name: "Orange", hex: "#FF9500"),
        NamedColorPreset(name: "Purple", hex: "#AF52DE")
    ]

    public static let virtualPointerOutline: [NamedColorPreset] = [
        NamedColorPreset(name: "Auto Contrast", hex: NoteFontColorPresets.autoContrastToken),
        NamedColorPreset(name: "Black", hex: "#000000"),
        NamedColorPreset(name: "White", hex: "#FFFFFF"),
        NamedColorPreset(name: "Yellow", hex: "#FFD60A"),
        NamedColorPreset(name: "Red", hex: "#FF3B30"),
        NamedColorPreset(name: "Blue", hex: "#007AFF"),
        NamedColorPreset(name: "Green", hex: "#34C759"),
        NamedColorPreset(name: "Orange", hex: "#FF9500"),
        NamedColorPreset(name: "Purple", hex: "#AF52DE")
    ]

    public static let pointerScales: [Double] = [1.0, 1.5, 2.0, 3.0, 4.0]
}

public enum PointerCoordinateMapper {
    /// Maps an AppKit global mouse coordinate (bottom-left origin) into normalized
    /// video coordinates (0...1, top-left origin) relative to an AppKit global capture rect.
    /// Returns nil when the pointer lies outside the captured region.
    public static func normalizedTopLeftPoint(
        mouseGlobalLocation: CGPoint,
        captureGlobalRect: CGRect
    ) -> CGPoint? {
        guard captureGlobalRect.width > 0, captureGlobalRect.height > 0 else {
            return nil
        }
        guard captureGlobalRect.contains(mouseGlobalLocation) else {
            return nil
        }
        let normX = (mouseGlobalLocation.x - captureGlobalRect.origin.x) / captureGlobalRect.width
        let normYFromBottom = (mouseGlobalLocation.y - captureGlobalRect.origin.y) / captureGlobalRect.height
        let normYFromTop = 1.0 - normYFromBottom
        return CGPoint(
            x: min(max(normX, 0.0), 1.0),
            y: min(max(normYFromTop, 0.0), 1.0)
        )
    }

    /// Converts a top-left normalized point into CoreImage bottom-left pixel coordinates
    /// inside a video frame of `videoSize`.
    public static func coreImagePixelPoint(
        normalizedTopLeft: CGPoint,
        videoSize: CGSize
    ) -> CGPoint {
        CGPoint(
            x: normalizedTopLeft.x * videoSize.width,
            y: (1.0 - normalizedTopLeft.y) * videoSize.height
        )
    }
}

/// Active left-mouse-click expanding ring animation math (0 → 2 cm radius over 2.0 s, then auto-disappears).
public struct ActiveClickRing: Equatable, Sendable {
    public let normalizedTopLeft: CGPoint
    public let progress: Double // 0.0 ... 1.0

    public init(normalizedTopLeft: CGPoint, progress: Double) {
        self.normalizedTopLeft = normalizedTopLeft
        self.progress = min(max(progress, 0.0), 1.0)
    }

    /// Physical 2 cm target radius in output video pixels (1080p baseline = 114 px ≈ 2.0 cm on standard macOS displays).
    public func radiusPixels(forVideoHeight videoHeight: CGFloat) -> CGFloat {
        let maxRadiusPx = 114.0 * max(0.65, Double(videoHeight) / 1080.0)
        // Smooth ease-out expansion from pointer tip (2 px) to full 2 cm radius
        let eased = 1.0 - pow(1.0 - progress, 2.0)
        return CGFloat(max(2.0, maxRadiusPx * eased))
    }

    /// Smooth fade-out so the ring stays visible as it expands and disappears cleanly at 2.0 seconds.
    public var opacity: Double {
        max(0.0, 1.0 - pow(progress, 1.6))
    }
}

public enum ClickRingAnimationMath {
    public static let durationSeconds: TimeInterval = 2.0

    public static func progress(elapsedSeconds: TimeInterval) -> Double? {
        guard elapsedSeconds >= 0, elapsedSeconds < durationSeconds else { return nil }
        return elapsedSeconds / durationSeconds
    }
}
