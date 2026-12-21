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
    /// (Insert Media Backdrop, Insert Image, Insert Video, Insert Embedded YouTube).
    public static let maxObjectsPerFunction: Int = 88

    public static func canInsert(currentCount: Int) -> Bool {
        currentCount >= 0 && currentCount < maxObjectsPerFunction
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
