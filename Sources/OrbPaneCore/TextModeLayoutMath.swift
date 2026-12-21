import Foundation
import CoreGraphics

public enum NoteFontFamily: String, Codable, CaseIterable, Sendable, Identifiable {
    case systemSans = "System Sans"
    case serif = "Serif"
    case monospace = "Monospace"
    case rounded = "Rounded"
    case avenirNext = "Avenir Next"

    public var id: String { rawValue }
    public var displayTitle: String { rawValue }
}

public enum NoteFontColorPresets {
    public static let autoContrastToken = "AUTO"

    public static let all: [NamedColorPreset] = [
        NamedColorPreset(name: "Auto Contrast", hex: autoContrastToken),
        NamedColorPreset(name: "Black", hex: "#000000"),
        NamedColorPreset(name: "White", hex: "#FFFFFF"),
        NamedColorPreset(name: "Blue", hex: "#007AFF"),
        NamedColorPreset(name: "Red", hex: "#E63946"),
        NamedColorPreset(name: "Green", hex: "#2A9D8F"),
        NamedColorPreset(name: "Orange", hex: "#FF9500"),
        NamedColorPreset(name: "Purple", hex: "#AF52DE")
    ]
}

public enum DynamicFontSizer {
    public static let defaultMinFontSize: CGFloat = 17.0
    public static let defaultMaxFontSize: CGFloat = 112.0

    /// Returns true only when the note has reached its minimum font size (17 pt)
    /// AND the laid-out content height overflows the visible single-page viewport.
    public static func doesOverflowSinglePage(
        fontSize: CGFloat,
        usedHeight: CGFloat,
        availableHeight: CGFloat,
        minFontSize: CGFloat = defaultMinFontSize
    ) -> Bool {
        guard fontSize <= minFontSize + 0.5 else { return false }
        return usedHeight > (availableHeight + 2.0)
    }

    /// Binary-searches for the largest font size in `[minFontSize, maxFontSize]` whose
    /// laid-out height fits cleanly within `availableHeight`.
    /// When `textIsEmpty`, returns `maxFontSize` so the initial blinking cursor at the
    /// top-left corner starts at the largest legible headline size and shrinks dynamically
    /// as more characters are typed.
    public static func computeOptimalFontSize(
        textIsEmpty: Bool,
        availableHeight: CGFloat,
        minFontSize: CGFloat = defaultMinFontSize,
        maxFontSize: CGFloat = defaultMaxFontSize,
        measureHeight: (CGFloat) -> CGFloat
    ) -> CGFloat {
        let lower = max(10.0, minFontSize)
        let upper = max(lower, maxFontSize)
        guard !textIsEmpty, availableHeight > 20 else {
            return upper
        }

        // Fast check: if even minFontSize overflows, return minFontSize so vertical scrolling takes over
        if measureHeight(lower) > availableHeight {
            return lower
        }
        // Fast check: if maxFontSize fits cleanly, return maxFontSize
        if measureHeight(upper) <= availableHeight {
            return upper
        }

        var lo = lower
        var hi = upper
        for _ in 0..<10 {
            let mid = (lo + hi) / 2.0
            if measureHeight(mid) <= availableHeight {
                lo = mid
            } else {
                hi = mid
            }
        }
        return floor(lo)
    }
}

public enum PiPExclusionMath {
    /// Computes the NSTextContainer exclusion rect in flipped (top-left origin) document
    /// coordinates so the PiP webcam bubble stays pinned at the exact same viewport spot
    /// while text, embedded images, and embedded videos wrap around it as the user scrolls.
    public static func documentExclusionRect(
        pipNormalized: NormalizedPiPRect,
        viewportSize: CGSize,
        scrollOffsetY: CGFloat,
        textContainerInset: CGSize = CGSize(width: 24, height: 24),
        padding: CGFloat = 16,
        leftAccessoryWidth: CGFloat = 0
    ) -> CGRect {
        let bubbleSide = min(pipNormalized.width * viewportSize.width, pipNormalized.height * viewportSize.height)
        let bubbleX = pipNormalized.x * viewportSize.width
        let bubbleYInViewport = pipNormalized.y * viewportSize.height

        let docX = bubbleX - leftAccessoryWidth - textContainerInset.width - padding
        let docY = scrollOffsetY + bubbleYInViewport - textContainerInset.height - padding
        let docWidth = bubbleSide + leftAccessoryWidth + padding * 2.0
        let docHeight = bubbleSide + padding * 2.0

        return CGRect(
            x: max(0, docX),
            y: max(0, docY),
            width: max(0, docWidth),
            height: max(0, docHeight)
        )
    }
}

public enum NotePageScrollMath {
    /// Computes the next vertical scroll offset (Page Down) with a safe line-preserving
    /// overlap margin so no text line is ever clipped, skipped, or hidden between pages.
    public static func nextPageOffsetY(
        currentOffsetY: CGFloat,
        viewportHeight: CGFloat,
        documentHeight: CGFloat,
        overlapMargin: CGFloat = 56
    ) -> CGFloat {
        let maxOffset = max(0, documentHeight - viewportHeight)
        guard maxOffset > 0, viewportHeight > 0 else { return 0 }
        let safeOverlap = min(max(overlapMargin, 24), viewportHeight * 0.35)
        let step = max(40, viewportHeight - safeOverlap)
        return min(maxOffset, max(0, currentOffsetY) + step)
    }

    /// Computes the previous vertical scroll offset (Page Up) with the same safe overlap margin.
    public static func previousPageOffsetY(
        currentOffsetY: CGFloat,
        viewportHeight: CGFloat,
        documentHeight: CGFloat,
        overlapMargin: CGFloat = 56
    ) -> CGFloat {
        let maxOffset = max(0, documentHeight - viewportHeight)
        guard maxOffset > 0, viewportHeight > 0 else { return 0 }
        let safeOverlap = min(max(overlapMargin, 24), viewportHeight * 0.35)
        let step = max(40, viewportHeight - safeOverlap)
        return max(0, min(maxOffset, currentOffsetY) - step)
    }
}
