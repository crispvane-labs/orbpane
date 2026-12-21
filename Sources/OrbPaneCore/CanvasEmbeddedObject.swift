import Foundation
import CoreGraphics

public enum EmbeddedMediaKind: Equatable, Sendable {
    case image(URL)
    case video(URL)
    case youtube(videoID: String, embedURL: URL, originalURL: String)
}

public enum YouTubeURLParser {
    /// Parses standard YouTube watch, short, shorts, and embed URLs into a validated 11-char video ID
    /// and privacy-enhanced youtube-nocookie embed URL.
    public static func parse(_ rawInput: String) -> (videoID: String, embedURL: URL)? {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let candidateString = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard let url = URL(string: candidateString),
              let host = url.host?.lowercased() else {
            return nil
        }

        var videoID: String?
        if host.contains("youtu.be") {
            videoID = url.pathComponents.dropFirst().first
        } else if host.contains("youtube.com") {
            if let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
               let v = comps.queryItems?.first(where: { $0.name == "v" })?.value {
                videoID = v
            } else {
                let parts = url.pathComponents.filter { $0 != "/" }
                if parts.count >= 2, ["embed", "shorts", "live"].contains(parts[0].lowercased()) {
                    videoID = parts[1]
                }
            }
        }

        guard let rawID = videoID else { return nil }
        let cleanID = String(rawID.prefix(11))
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        guard cleanID.count == 11,
              cleanID.unicodeScalars.allSatisfy({ allowed.contains($0) }),
              let embedURL = URL(string: "https://www.youtube-nocookie.com/embed/\(cleanID)?rel=0&modestbranding=1") else {
            return nil
        }
        return (cleanID, embedURL)
    }
}

public struct CanvasEmbeddedObject: Identifiable, Equatable, Sendable {
    public let id: UUID
    public var kind: EmbeddedMediaKind
    /// Position in top-left-origin canvas document coordinates
    public var docX: CGFloat
    public var docY: CGFloat
    public var width: CGFloat
    public var height: CGFloat

    public init(
        id: UUID = UUID(),
        kind: EmbeddedMediaKind,
        docX: CGFloat = 48,
        docY: CGFloat = 140,
        width: CGFloat = 384,
        height: CGFloat = 216
    ) {
        self.id = id
        self.kind = kind
        self.docX = max(0, docX)
        self.docY = max(0, docY)
        self.width = min(max(width, 140), 960)
        self.height = min(max(height, 100), 720)
    }

    /// Computes the NSTextContainer exclusion rectangle in document coordinates so typed text
    /// wraps 360° cleanly around this object without ever overlapping it.
    public func documentExclusionRect(
        textContainerInset: CGSize = CGSize(width: 24, height: 24),
        padding: CGFloat = 14
    ) -> CGRect {
        CGRect(
            x: max(0, docX - textContainerInset.width - padding),
            y: max(0, docY - textContainerInset.height - padding),
            width: width + padding * 2.0,
            height: height + padding * 2.0
        )
    }
}
