import Foundation
import UniformTypeIdentifiers

public enum CanvasMediaKind: Equatable, Sendable {
    case none
    case image(URL)
    case video(URL)

    public var url: URL? {
        switch self {
        case .none: return nil
        case .image(let url), .video(let url): return url
        }
    }

    public var isVideo: Bool {
        if case .video = self { return true }
        return false
    }
}

public enum CanvasSecurityLimits {
    /// Cybersecurity cap: maximum number of inserted objects allowed per function
    /// (Insert Backdrop, Insert Image, Insert Video, Insert Embedded YouTube).
    public static let maxObjectsPerFunction: Int = 88

    /// Default maximum slides limit in Slides mode (user-configurable in Settings).
    public static let defaultMaxSlidesLimit: Int = 888

    public static func canInsert(currentCount: Int, limit: Int = maxObjectsPerFunction) -> Bool {
        let safeLimit = max(1, limit)
        return currentCount >= 0 && currentCount < safeLimit
    }
}

/// Represents a single Google Slides–style slide in Studio Canvas Slides mode.
public struct CanvasSlide: Identifiable, Equatable, Sendable {
    public let id: UUID
    public var text: String
    public var backdropKind: CanvasMediaKind
    public var embeddedObjects: [CanvasEmbeddedObject]

    public init(
        id: UUID = UUID(),
        text: String = "",
        backdropKind: CanvasMediaKind = .none,
        embeddedObjects: [CanvasEmbeddedObject] = []
    ) {
        self.id = id
        self.text = text
        self.backdropKind = backdropKind
        self.embeddedObjects = embeddedObjects
    }
}

/// Pure, unit-testable state machine for Google Slides–style slide management.
public struct SlideDeckState: Equatable, Sendable {
    public private(set) var slides: [CanvasSlide]
    public private(set) var selectedIndex: Int

    public init(slides: [CanvasSlide] = [CanvasSlide()], selectedIndex: Int = 0) {
        let safeSlides = slides.isEmpty ? [CanvasSlide()] : slides
        self.slides = safeSlides
        self.selectedIndex = min(max(0, selectedIndex), safeSlides.count - 1)
    }

    public var currentSlide: CanvasSlide {
        slides[selectedIndex]
    }

    /// Number of slides that hold a backdrop now, derived from the deck so that it cannot drift.
    public var backdropCount: Int {
        slides.reduce(0) { $0 + ($1.backdropKind == .none ? 0 : 1) }
    }

    /// True when the current slide may receive a backdrop. Replacing its existing one is always allowed.
    public func canPlaceBackdropOnCurrentSlide(limit: Int = CanvasSecurityLimits.maxObjectsPerFunction) -> Bool {
        currentSlide.backdropKind != .none || CanvasSecurityLimits.canInsert(currentCount: backdropCount, limit: limit)
    }

    /// Appends a new blank slide (capped at `maxLimit`, default 888) and selects it.
    @discardableResult
    public mutating func addSlide(maxLimit: Int = CanvasSecurityLimits.defaultMaxSlidesLimit) -> Bool {
        guard CanvasSecurityLimits.canInsert(currentCount: slides.count, limit: maxLimit) else {
            return false
        }
        slides.append(CanvasSlide())
        selectedIndex = slides.count - 1
        return true
    }

    /// Deletes the currently selected slide. If only one slide exists, resets it to a blank Slide 1.
    public mutating func deleteCurrentSlide() {
        if slides.count <= 1 {
            slides = [CanvasSlide()]
            selectedIndex = 0
            return
        }
        slides.remove(at: selectedIndex)
        selectedIndex = min(selectedIndex, slides.count - 1)
    }

    public mutating func selectSlide(at index: Int) {
        guard slides.indices.contains(index) else { return }
        selectedIndex = index
    }

    public mutating func updateCurrentText(_ text: String) {
        slides[selectedIndex].text = text
    }

    public mutating func updateCurrentBackdrop(_ kind: CanvasMediaKind) {
        slides[selectedIndex].backdropKind = kind
    }

    public mutating func updateCurrentEmbeddedObjects(_ objects: [CanvasEmbeddedObject]) {
        slides[selectedIndex].embeddedObjects = objects
    }
}

public enum CanvasMediaValidator {
    public static let supportedImageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "heic", "heif", "webp", "tiff", "tif", "gif", "bmp", "svg", "avif"
    ]

    public static let supportedVideoExtensions: Set<String> = [
        "mp4", "mov", "m4v", "mkv", "webm", "avi", "mpg", "mpeg", "m2v",
        "ts", "mts", "m2ts", "3gp", "3g2", "flv", "f4v", "wmv", "asf",
        "ogv", "vob", "divx", "rm", "rmvb", "hevc", "h264", "h265"
    ]

    public static func classify(url: URL) -> CanvasMediaKind {
        let ext = url.pathExtension.lowercased()
        if supportedImageExtensions.contains(ext) {
            return .image(url)
        }
        if supportedVideoExtensions.contains(ext) {
            return .video(url)
        }
        if !ext.isEmpty, let utType = UTType(filenameExtension: ext) {
            if utType.conforms(to: .image) {
                return .image(url)
            }
            if utType.conforms(to: .movie) || utType.conforms(to: .video) {
                return .video(url)
            }
            if utType.conforms(to: .audiovisualContent) && !utType.conforms(to: .audio) {
                return .video(url)
            }
        }
        return .none
    }

    public static func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "00:00" }
        let total = Int(seconds.rounded(.down))
        let mins = total / 60
        let secs = total % 60
        return String(format: "%02d:%02d", mins, secs)
    }
}
