import Foundation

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

public enum CanvasMediaValidator {
    public static let supportedImageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "heic", "webp", "tiff", "tif", "gif"
    ]

    public static let supportedVideoExtensions: Set<String> = [
        "mp4", "mov", "m4v"
    ]

    public static func classify(url: URL) -> CanvasMediaKind {
        let ext = url.pathExtension.lowercased()
        if supportedImageExtensions.contains(ext) {
            return .image(url)
        }
        if supportedVideoExtensions.contains(ext) {
            return .video(url)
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
