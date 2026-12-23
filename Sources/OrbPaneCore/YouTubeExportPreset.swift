import Foundation
import CoreGraphics
import AVFoundation

public enum YouTubeVideoCodec: String, Codable, CaseIterable, Sendable, Identifiable {
    case h264
    case hevc

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .h264: return "H.264 (YouTube Default)"
        case .hevc: return "HEVC / H.265"
        }
    }

    public var avCodecType: AVVideoCodecType {
        switch self {
        case .h264: return .h264
        case .hevc: return .hevc
        }
    }
}

public struct NormalizedRegionRect: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double = 0.15, y: Double = 0.15, width: Double = 0.70, height: Double = 0.70) {
        let clampedW = min(max(width, 0.05), 1.0)
        let clampedH = min(max(height, 0.05), 1.0)
        self.width = clampedW
        self.height = clampedH
        self.x = min(max(x, 0.0), 1.0 - clampedW)
        self.y = min(max(y, 0.0), 1.0 - clampedH)
    }
}

public struct YouTubeExportConfiguration: Sendable, Equatable {
    public let resolution: YouTubeResolution
    public let codec: YouTubeVideoCodec
    public let frameRate: Int
    public let optimizeForNetworkUse: Bool
    public let audioSampleRate: Double
    public let audioChannels: Int
    public let audioBitrate: Int

    public init(
        resolution: YouTubeResolution = .hd1080p,
        codec: YouTubeVideoCodec = .h264,
        frameRate: Int = 30
    ) {
        self.resolution = resolution
        self.codec = codec
        self.frameRate = frameRate == 60 ? 60 : 30
        self.optimizeForNetworkUse = true
        self.audioSampleRate = 48_000
        self.audioChannels = 2
        self.audioBitrate = 192_000
    }

    public var effectiveVideoBitrate: Int {
        let base = resolution.targetVideoBitrate
        return frameRate == 60 ? Int(Double(base) * 1.45) : base
    }

    public func makeVideoOutputSettings() -> [String: Any] {
        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: effectiveVideoBitrate,
            AVVideoExpectedSourceFrameRateKey: frameRate,
            AVVideoMaxKeyFrameIntervalKey: frameRate * 2
        ]
        if codec == .h264 {
            compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel
            compression[AVVideoAllowFrameReorderingKey] = true
        }
        return [
            AVVideoCodecKey: codec.avCodecType,
            AVVideoWidthKey: resolution.width,
            AVVideoHeightKey: resolution.height,
            AVVideoScalingModeKey: AVVideoScalingModeResizeAspect,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
            ],
            AVVideoCompressionPropertiesKey: compression
        ]
    }

    public func makeAudioOutputSettings() -> [String: Any] {
        [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: audioSampleRate,
            AVNumberOfChannelsKey: audioChannels,
            AVEncoderBitRateKey: audioBitrate
        ]
    }

    public static func defaultFilename(for date: Date = Date(), resolution: YouTubeResolution) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let tag: String
        switch resolution {
        case .uhd4K: tag = "4K"
        case .hd1080p: tag = "1080p"
        case .hd720p: tag = "720p"
        }
        return "OrbPane_\(formatter.string(from: date))_\(tag).mp4"
    }
}

public enum CaptureRegionMath {
    public static let minimumDimensionPoints: CGFloat = 64

    /// Converts a top-left-origin display selection rectangle, clamps it to display bounds,
    /// enforces minimum 64x64 dimensions, and rounds to even pixel boundaries for H.264/HEVC.
    public static func sanitizedSourceRect(_ rawRect: CGRect, within displaySize: CGSize) -> CGRect {
        guard displaySize.width >= minimumDimensionPoints,
              displaySize.height >= minimumDimensionPoints else {
            return CGRect(origin: .zero, size: displaySize)
        }

        let w = min(max(rawRect.width, minimumDimensionPoints), displaySize.width)
        let h = min(max(rawRect.height, minimumDimensionPoints), displaySize.height)
        let x = min(max(rawRect.origin.x, 0), displaySize.width - w)
        let y = min(max(rawRect.origin.y, 0), displaySize.height - h)

        let evenX = floor(x / 2) * 2
        let evenY = floor(y / 2) * 2
        let evenW = max(minimumDimensionPoints, floor(w / 2) * 2)
        let evenH = max(minimumDimensionPoints, floor(h / 2) * 2)

        return CGRect(
            x: min(evenX, max(0, displaySize.width - evenW)),
            y: min(evenY, max(0, displaySize.height - evenH)),
            width: min(evenW, displaySize.width),
            height: min(evenH, displaySize.height)
        )
    }

    /// Converts an AppKit bottom-left-origin global screen rect on a display into
    /// a ScreenCaptureKit top-left-origin display-local sourceRect.
    public static func appKitToDisplayLocalRect(_ globalRect: CGRect, displayFrame: CGRect) -> CGRect {
        let localX = globalRect.origin.x - displayFrame.origin.x
        let topOffset = (displayFrame.origin.y + displayFrame.height) - (globalRect.origin.y + globalRect.height)
        let raw = CGRect(x: localX, y: topOffset, width: globalRect.width, height: globalRect.height)
        return sanitizedSourceRect(raw, within: displayFrame.size)
    }

    public static func sourceRect(from normalized: NormalizedRegionRect, displaySize: CGSize) -> CGRect {
        let raw = CGRect(
            x: normalized.x * displaySize.width,
            y: normalized.y * displaySize.height,
            width: normalized.width * displaySize.width,
            height: normalized.height * displaySize.height
        )
        return sanitizedSourceRect(raw, within: displaySize)
    }

    public static func normalizedRect(from displayLocalRect: CGRect, displaySize: CGSize) -> NormalizedRegionRect {
        guard displaySize.width > 0, displaySize.height > 0 else {
            return NormalizedRegionRect()
        }
        return NormalizedRegionRect(
            x: displayLocalRect.origin.x / displaySize.width,
            y: displayLocalRect.origin.y / displaySize.height,
            width: displayLocalRect.width / displaySize.width,
            height: displayLocalRect.height / displaySize.height
        )
    }

    /// Pixel size to request from ScreenCaptureKit: the largest even size with the source's own aspect
    /// ratio that fits in the export frame. The stream then contains no letterbox bars of its own, so
    /// `FrameCompositor` adds the bars and its pointer / click-ring mapping matches the content.
    public static func streamPixelSize(sourceSize: CGSize, into targetSize: CGSize) -> (width: Int, height: Int) {
        let fit = aspectFitRect(sourceSize: sourceSize, into: targetSize)
        func even(_ v: CGFloat) -> Int { max(2, Int((v / 2).rounded(.down)) * 2) }
        return (even(fit.width), even(fit.height))
    }

    /// Computes an aspect-preserving fit rectangle inside a target YouTube frame (4K / 1080p / 720p).
    public static func aspectFitRect(sourceSize: CGSize, into targetSize: CGSize) -> CGRect {
        guard sourceSize.width > 0, sourceSize.height > 0,
              targetSize.width > 0, targetSize.height > 0 else {
            return CGRect(origin: .zero, size: targetSize)
        }
        let scale = min(targetSize.width / sourceSize.width, targetSize.height / sourceSize.height)
        let fittedW = (sourceSize.width * scale).rounded()
        let fittedH = (sourceSize.height * scale).rounded()
        let originX = ((targetSize.width - fittedW) / 2.0).rounded()
        let originY = ((targetSize.height - fittedH) / 2.0).rounded()
        return CGRect(x: originX, y: originY, width: fittedW, height: fittedH)
    }
}

public final class OutputFolderBookmarkStore: @unchecked Sendable {
    public static let defaultBookmarkKey = "com.crispvanelabs.orbpane.outputFolderBookmark.v1"

    private let defaults: UserDefaults
    private let key: String

    public init(
        defaults: UserDefaults = .standard,
        key: String = OutputFolderBookmarkStore.defaultBookmarkKey
    ) {
        self.defaults = defaults
        self.key = key
    }

    public func saveFolderURL(_ url: URL) throws {
        #if os(macOS)
        let data = try url.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        #else
        let data = try url.bookmarkData()
        #endif
        defaults.set(data, forKey: key)
    }

    public func resolveFolderURL() -> URL? {
        guard let data = defaults.data(forKey: key) else { return nil }
        var isStale = false
        guard let url = try? URL(
            resolvingBookmarkData: data,
            options: [.withSecurityScope],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        ) else {
            return nil
        }
        if isStale {
            try? saveFolderURL(url)
        }
        return url
    }

    public func clearBookmark() {
        defaults.removeObject(forKey: key)
    }
}

/// Describes how a multi-display Custom Region intersects one connected display and where
/// that display's captured slice maps inside the unified stitched recording canvas.
public struct MultiDisplayRegionSlice: Equatable, Sendable {
    public let displayIndex: Int
    public let displayFrame: CGRect
    public let intersectionGlobalRect: CGRect
    /// ScreenCaptureKit top-left-origin display-local `sourceRect` for this display.
    public let sourceLocalTopLeftRect: CGRect
    /// Normalized `[0, 1]` placement rect inside the stitched recording canvas (bottom-left CoreImage origin).
    public let canvasNormalizedRect: CGRect

    public init(
        displayIndex: Int,
        displayFrame: CGRect,
        intersectionGlobalRect: CGRect,
        sourceLocalTopLeftRect: CGRect,
        canvasNormalizedRect: CGRect
    ) {
        self.displayIndex = displayIndex
        self.displayFrame = displayFrame
        self.intersectionGlobalRect = intersectionGlobalRect
        self.sourceLocalTopLeftRect = sourceLocalTopLeftRect
        self.canvasNormalizedRect = canvasNormalizedRect
    }
}

public enum MultiDisplayRegionMath {
    /// Returns the union bounding box spanning all connected live displays (in AppKit global coordinates).
    public static func unionFrame(of displayFrames: [CGRect]) -> CGRect {
        guard let first = displayFrames.first else {
            return CGRect(x: 0, y: 0, width: 1440, height: 900)
        }
        return displayFrames.dropFirst().reduce(first) { $0.union($1) }
    }

    /// Computes every connected display intersected by `globalRegion` (minimum 2×2 pt overlap)
    /// along with its ScreenCaptureKit `sourceRect` and bottom-left normalized canvas placement rect.
    public static func intersectingSlices(
        globalRegion: CGRect,
        displayFrames: [CGRect]
    ) -> [MultiDisplayRegionSlice] {
        guard globalRegion.width > 1, globalRegion.height > 1 else { return [] }
        var slices: [MultiDisplayRegionSlice] = []
        for (idx, dispFrame) in displayFrames.enumerated() {
            let inter = globalRegion.intersection(dispFrame)
            guard !inter.isNull, inter.width >= 2, inter.height >= 2 else { continue }
            let localRect = CaptureRegionMath.appKitToDisplayLocalRect(inter, displayFrame: dispFrame)
            let normRect = CGRect(
                x: (inter.origin.x - globalRegion.origin.x) / globalRegion.width,
                y: (inter.origin.y - globalRegion.origin.y) / globalRegion.height,
                width: inter.width / globalRegion.width,
                height: inter.height / globalRegion.height
            )
            slices.append(
                MultiDisplayRegionSlice(
                    displayIndex: idx,
                    displayFrame: dispFrame,
                    intersectionGlobalRect: inter,
                    sourceLocalTopLeftRect: localRect,
                    canvasNormalizedRect: normRect
                )
            )
        }
        return slices
    }
}

/// Pure-Swift geometry helper for positioning the 2-second Keyboard Shortcut HUD across every
/// recording mode (Custom Region, App Window, Full Screen, Text Mode, Slides, multi-display)
/// while guaranteeing the Keyboard Shortcut HUD GUI NEVER overlaps the bottom caption box GUI.
public enum KeystrokeHUDPlacementMath {
    /// Default horizontal center (50% across frame).
    public static let defaultNormalizedX: Double = 0.50
    /// Default vertical center in top-left normalized coordinates (72% from top = 28% above bottom,
    /// cleanly above the bottom 22% caption box safe band).
    public static let defaultNormalizedY: Double = 0.72
    /// Bottom fraction of any video/screen frame reserved exclusively for captions / subtitle boxes.
    public static let captionReservedBottomFraction: CGFloat = 0.22

    /// Reserved bottom caption band in CoreImage (bottom-left origin) coordinates.
    public static func captionReservedBandInCoreImage(canvasSize: CGSize) -> CGRect {
        let bandHeight = max(0, canvasSize.height * captionReservedBottomFraction)
        return CGRect(x: 0, y: 0, width: canvasSize.width, height: bandHeight)
    }

    /// Computes a bottom-left CoreImage origin for `badgeSize` inside `canvasSize` from top-left
    /// normalized center `(normalizedX, normalizedY)`, strictly clamped inside `canvasSize` and
    /// guaranteed never to intersect the reserved bottom caption band.
    public static func captionSafeOriginInCoreImage(
        normalizedX: Double,
        normalizedY: Double,
        badgeSize: CGSize,
        canvasSize: CGSize,
        margin: CGFloat = 16
    ) -> CGPoint {
        let safeMargin = max(0, margin)
        let minX = safeMargin
        let maxX = max(minX, canvasSize.width - badgeSize.width - safeMargin)
        let desiredCenterX = CGFloat(min(max(normalizedX, 0.0), 1.0)) * canvasSize.width
        let x = min(max(minX, desiredCenterX - badgeSize.width / 2.0), maxX)

        // CoreImage Y=0 is bottom; top-left normalizedY=0 maps to top (canvasSize.height)
        let desiredCenterY = (1.0 - CGFloat(min(max(normalizedY, 0.0), 1.0))) * canvasSize.height
        let captionTopY = captionReservedBandInCoreImage(canvasSize: canvasSize).maxY + safeMargin
        let maxY = max(0, canvasSize.height - badgeSize.height - safeMargin)
        let minY = min(captionTopY, maxY)
        let y = min(max(minY, desiredCenterY - badgeSize.height / 2.0), maxY)
        return CGPoint(x: x, y: y)
    }

    /// Computes a bottom-left AppKit screen origin for `badgeSize` inside `screenFrame`, strictly
    /// clamped inside `screenFrame` and guaranteed never to overlap the bottom caption band.
    public static func captionSafeOriginInAppKit(
        normalizedX: Double,
        normalizedY: Double,
        badgeSize: CGSize,
        screenFrame: CGRect,
        margin: CGFloat = 16
    ) -> CGPoint {
        let local = captionSafeOriginInCoreImage(
            normalizedX: normalizedX,
            normalizedY: normalizedY,
            badgeSize: badgeSize,
            canvasSize: screenFrame.size,
            margin: margin
        )
        return CGPoint(x: screenFrame.origin.x + local.x, y: screenFrame.origin.y + local.y)
    }

    /// Converts an AppKit screen origin (bottom-left) of `badgeSize` back into top-left normalized
    /// center coordinates `(normalizedX, normalizedY)` in `[0, 1]`.
    public static func normalizedCenterFromAppKit(
        origin: CGPoint,
        badgeSize: CGSize,
        screenFrame: CGRect
    ) -> (x: Double, y: Double) {
        let w = max(screenFrame.width, 1)
        let h = max(screenFrame.height, 1)
        let centerX = origin.x + badgeSize.width / 2.0 - screenFrame.origin.x
        let centerYFromBottom = origin.y + badgeSize.height / 2.0 - screenFrame.origin.y
        let normX = min(max(Double(centerX / w), 0.0), 1.0)
        let normY = min(max(1.0 - Double(centerYFromBottom / h), 0.0), 1.0)
        return (normX, normY)
    }
}
