import Foundation
import CoreGraphics

public enum CanvasArrowStyle: String, Equatable, CaseIterable, Sendable, Identifiable {
    case singleHead
    case doubleHead

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .singleHead: return "Single Head Arrow"
        case .doubleHead: return "Double Head Arrow"
        }
    }
}

public enum CanvasShapeKind: String, Equatable, CaseIterable, Sendable, Identifiable {
    case circle
    case diamond
    case rectangle
    case triangle

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .circle: return "Circle"
        case .diamond: return "Diamond"
        case .rectangle: return "Rectangle"
        case .triangle: return "Triangle"
        }
    }

    /// Computes the safe interior text cavity rectangle inside the shape's border
    /// so auto-sizing text fills the cavity without overlapping the stroke edges.
    public func textCavityRect(in bodySize: CGSize) -> CGRect {
        let w = max(40, bodySize.width)
        let h = max(40, bodySize.height)
        switch self {
        case .rectangle:
            let padX = min(22, w * 0.12)
            let padY = min(22, h * 0.12)
            return CGRect(x: padX, y: padY, width: max(24, w - padX * 2), height: max(24, h - padY * 2))
        case .circle:
            let cw = max(24, (w - 28) * 0.66)
            let ch = max(24, (h - 28) * 0.66)
            return CGRect(x: (w - cw) / 2.0, y: (h - ch) / 2.0, width: cw, height: ch)
        case .diamond:
            let cw = max(24, (w - 28) * 0.46)
            let ch = max(24, (h - 28) * 0.46)
            return CGRect(x: (w - cw) / 2.0, y: (h - ch) / 2.0, width: cw, height: ch)
        case .triangle:
            let cw = max(24, (w - 28) * 0.48)
            let ch = max(24, (h - 28) * 0.42)
            let originY = min(h - ch - 18, h * 0.46)
            return CGRect(x: (w - cw) / 2.0, y: max(18, originY), width: cw, height: ch)
        }
    }
}

public struct CanvasDrawingPoint: Equatable, Sendable {
    /// Normalized coordinates in `[0, 1]` relative to the drawing pad's interior bounds
    /// so strokes scale smoothly when the drawing window is enlarged or shrunk.
    public var x: CGFloat
    public var y: CGFloat

    public init(x: CGFloat, y: CGFloat) {
        self.x = min(max(0, x), 1)
        self.y = min(max(0, y), 1)
    }
}

public struct CanvasDrawingStroke: Identifiable, Equatable, Sendable {
    public let id: UUID
    public var points: [CanvasDrawingPoint]
    public var lineWidth: CGFloat
    /// Empty string uses high-contrast monochrome foreground (`palette.primaryText`).
    public var colorHex: String

    public init(
        id: UUID = UUID(),
        points: [CanvasDrawingPoint],
        lineWidth: CGFloat = 4.0,
        colorHex: String = ""
    ) {
        self.id = id
        self.points = points
        self.lineWidth = min(max(1.5, lineWidth), 24.0)
        self.colorHex = colorHex
    }
}

public struct CanvasDrawingData: Equatable, Sendable {
    public var strokes: [CanvasDrawingStroke]
    public var isFrameVisible: Bool
    public var activeColorHex: String
    public var activeLineWidth: CGFloat

    public init(
        strokes: [CanvasDrawingStroke] = [],
        isFrameVisible: Bool = true,
        activeColorHex: String = "",
        activeLineWidth: CGFloat = 4.0
    ) {
        self.strokes = strokes
        self.isFrameVisible = isFrameVisible
        self.activeColorHex = activeColorHex
        self.activeLineWidth = min(max(1.5, activeLineWidth), 24.0)
    }
}

public enum CanvasLayerOrderAction: String, CaseIterable, Equatable, Sendable, Identifiable {
    case sendToFrontmost
    case oneStepForward
    case bringToBottom
    case oneStepBackwards

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .sendToFrontmost: return "Send to Frontmost"
        case .oneStepForward: return "One Step Forward"
        case .bringToBottom: return "Bring to Bottom"
        case .oneStepBackwards: return "One Step Backwards"
        }
    }
}

public enum CanvasLayerOrderMath {
    /// Reorders `objects` where index `0` is the bottom-most layer and `objects.count - 1`
    /// is the frontmost (top-most) layer rendered on top of all other objects.
    public static func reorder(
        _ objects: [CanvasEmbeddedObject],
        id: UUID,
        action: CanvasLayerOrderAction
    ) -> [CanvasEmbeddedObject] {
        guard let idx = objects.firstIndex(where: { $0.id == id }), objects.count > 1 else {
            return objects
        }
        var result = objects
        switch action {
        case .sendToFrontmost:
            guard idx < result.count - 1 else { return result }
            let item = result.remove(at: idx)
            result.append(item)
        case .oneStepForward:
            guard idx < result.count - 1 else { return result }
            result.swapAt(idx, idx + 1)
        case .bringToBottom:
            guard idx > 0 else { return result }
            let item = result.remove(at: idx)
            result.insert(item, at: 0)
        case .oneStepBackwards:
            guard idx > 0 else { return result }
            result.swapAt(idx, idx - 1)
        }
        return result
    }
}

public struct CanvasTextboxBorderVisibility: Equatable, Sendable {
    public var showTop: Bool
    public var showBottom: Bool
    public var showLeft: Bool
    public var showRight: Bool

    public static let all = CanvasTextboxBorderVisibility(
        showTop: true,
        showBottom: true,
        showLeft: true,
        showRight: true
    )

    public init(
        showTop: Bool = true,
        showBottom: Bool = true,
        showLeft: Bool = true,
        showRight: Bool = true
    ) {
        self.showTop = showTop
        self.showBottom = showBottom
        self.showLeft = showLeft
        self.showRight = showRight
    }

    public var allHidden: Bool {
        !showTop && !showBottom && !showLeft && !showRight
    }

    public mutating func toggleAllBorders() {
        let next = allHidden
        showTop = next
        showBottom = next
        showLeft = next
        showRight = next
    }
}

public enum EmbeddedMediaKind: Equatable, Sendable {
    case image(URL)
    case video(URL)
    case youtube(videoID: String, embedURL: URL, originalURL: String)
    case textbox(text: String, borders: CanvasTextboxBorderVisibility = .all)
    case line
    case arrow(style: CanvasArrowStyle)
    case shape(kind: CanvasShapeKind, text: String, isFilled: Bool = false)
    case drawing(CanvasDrawingData)
}

public struct RawWindowDescriptor: Equatable, Sendable {
    public let id: UInt32
    public let appName: String
    public let title: String

    public init(id: UInt32, appName: String, title: String) {
        self.id = id
        self.appName = appName
        self.title = title
    }
}

public struct FormattedWindowEntry: Equatable, Sendable {
    public let id: UInt32
    public let appName: String
    public let title: String
    public let displayLabel: String

    public init(id: UInt32, appName: String, title: String, displayLabel: String) {
        self.id = id
        self.appName = appName
        self.title = title
        self.displayLabel = displayLabel
    }
}

public enum WindowListFormatter {
    /// Formats each window as "App Name — Window Title" (or "App Name" if untitled/identical),
    /// sorts alphabetically (case-insensitive), and appends a unique ascending numeric index
    /// starting from "1" whenever multiple entries share the exact same label.
    public static func formatAndSort(_ raw: [RawWindowDescriptor]) -> [FormattedWindowEntry] {
        let baseEntries: [(raw: RawWindowDescriptor, baseLabel: String)] = raw.map { item in
            let cleanApp = item.appName.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanTitle = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let base: String
            if cleanTitle.isEmpty || cleanTitle.caseInsensitiveCompare(cleanApp) == .orderedSame {
                base = cleanApp
            } else {
                base = "\(cleanApp) — \(cleanTitle)"
            }
            return (item, base)
        }

        let sorted = baseEntries.sorted { lhs, rhs in
            let cmp = lhs.baseLabel.localizedCaseInsensitiveCompare(rhs.baseLabel)
            if cmp != .orderedSame {
                return cmp == .orderedAscending
            }
            return lhs.raw.id < rhs.raw.id
        }

        var totalCounts: [String: Int] = [:]
        for entry in sorted {
            totalCounts[entry.baseLabel.lowercased(), default: 0] += 1
        }

        var runningIndex: [String: Int] = [:]
        return sorted.map { entry in
            let key = entry.baseLabel.lowercased()
            let finalLabel: String
            if (totalCounts[key] ?? 0) > 1 {
                let nextNum = (runningIndex[key] ?? 0) + 1
                runningIndex[key] = nextNum
                finalLabel = "\(entry.baseLabel) \(nextNum)"
            } else {
                finalLabel = entry.baseLabel
            }
            return FormattedWindowEntry(
                id: entry.raw.id,
                appName: entry.raw.appName,
                title: entry.raw.title,
                displayLabel: finalLabel
            )
        }
    }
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
        if host == "youtu.be" || host == "www.youtu.be" {
            videoID = url.pathComponents.dropFirst().first
        } else if isYouTubeHost(host) {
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
        guard isValidVideoID(cleanID),
              let embedURL = URL(string: "https://www.youtube-nocookie.com/embed/\(cleanID)?rel=0&modestbranding=1") else {
            return nil
        }
        return (cleanID, embedURL)
    }

    /// Exactly 11 ASCII characters from YouTube's ID alphabet (`CharacterSet.alphanumerics` also accepts non-ASCII letters).
    public static func isValidVideoID(_ id: String) -> Bool {
        id.utf8.count == 11 && id.utf8.allSatisfy { b in
            (48...57).contains(b) || (65...90).contains(b) || (97...122).contains(b) || b == 45 || b == 95
        }
    }

    /// Matches the domain and its subdomains only, never look-alikes such as `youtube.com.example.org`.
    private static func isYouTubeHost(_ host: String) -> Bool {
        ["youtube.com", "youtube-nocookie.com"].contains { host == $0 || host.hasSuffix("." + $0) }
    }
}

public enum YouTubeSearchURLBuilder {
    /// Percent-encodes everything outside the RFC 3986 unreserved set, so `&`, `+`, `#` and `=` stay part
    /// of the query text instead of cutting it short or adding parameters.
    public static func url(forQuery query: String) -> URL? {
        let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: unreserved) else { return nil }
        return URL(string: "https://www.youtube.com/results?search_query=\(encoded)")
    }
}

public struct YouTubeSearchResult: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let channel: String
    public let duration: String
    public let thumbnailURL: URL?
    public let embedURL: URL
    public let watchURL: String

    public init(videoID: String, title: String, channel: String, duration: String) {
        self.id = videoID
        self.title = title
        self.channel = channel
        self.duration = duration
        self.thumbnailURL = URL(string: "https://i.ytimg.com/vi/\(videoID)/hqdefault.jpg")
        self.embedURL = URL(string: "https://www.youtube-nocookie.com/embed/\(videoID)?rel=0&modestbranding=1")!
        self.watchURL = "https://www.youtube.com/watch?v=\(videoID)"
    }
}

public enum YouTubeSearchParser {
    /// Parses YouTube search results JSON (`ytInitialData` embedded inside YouTube search HTML)
    /// with zero API key required, returning deduplicated video results.
    public static func parseResults(fromHTML html: String, limit: Int = 12) -> [YouTubeSearchResult] {
        guard let jsonData = extractInitialDataJSON(from: html),
              let root = try? JSONSerialization.jsonObject(with: jsonData) else {
            return []
        }

        var results: [YouTubeSearchResult] = []
        var seenIDs: Set<String> = []
        collectVideoRenderers(from: root, into: &results, seenIDs: &seenIDs, limit: limit)
        return results
    }

    private static func extractInitialDataJSON(from html: String) -> Data? {
        let markers = ["var ytInitialData = ", "window[\"ytInitialData\"] = ", "ytInitialData = "]
        for marker in markers {
            guard let startRange = html.range(of: marker) else { continue }
            let tail = html[startRange.upperBound...]
            guard let endRange = tail.range(of: ";</script>") ?? tail.range(of: ";\n") else { continue }
            let jsonString = String(tail[..<endRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            if let data = jsonString.data(using: .utf8) {
                return data
            }
        }
        return nil
    }

    private static func collectVideoRenderers(
        from node: Any,
        into results: inout [YouTubeSearchResult],
        seenIDs: inout Set<String>,
        limit: Int
    ) {
        guard results.count < limit else { return }
        if let dict = node as? [String: Any] {
            if let vr = dict["videoRenderer"] as? [String: Any],
               let videoID = vr["videoId"] as? String,
               YouTubeURLParser.isValidVideoID(videoID),
               !seenIDs.contains(videoID) {
                let title = extractText(from: vr["title"]) ?? "YouTube Video"
                let channel = extractText(from: vr["ownerText"]) ?? extractText(from: vr["longBylineText"]) ?? "YouTube"
                let duration = extractText(from: vr["lengthText"]) ?? ""
                seenIDs.insert(videoID)
                results.append(YouTubeSearchResult(videoID: videoID, title: title, channel: channel, duration: duration))
            }
            for value in dict.values {
                collectVideoRenderers(from: value, into: &results, seenIDs: &seenIDs, limit: limit)
                if results.count >= limit { return }
            }
        } else if let arr = node as? [Any] {
            for item in arr {
                collectVideoRenderers(from: item, into: &results, seenIDs: &seenIDs, limit: limit)
                if results.count >= limit { return }
            }
        }
    }

    private static func extractText(from obj: Any?) -> String? {
        guard let dict = obj as? [String: Any] else { return nil }
        if let simple = dict["simpleText"] as? String, !simple.isEmpty {
            return simple
        }
        if let runs = dict["runs"] as? [[String: Any]] {
            let joined = runs.compactMap { $0["text"] as? String }.joined()
            if !joined.isEmpty { return joined }
        }
        return nil
    }
}

public enum CanvasRotationMath {
    /// Normalizes any clockwise or counter-clockwise angle into `[0, 360)`.
    public static func normalizedDegrees(_ raw: Double) -> Double {
        let mod = raw.truncatingRemainder(dividingBy: 360.0)
        return mod < 0 ? mod + 360.0 : mod
    }

    /// Computes angle in degrees from `center` to `point` (clockwise positive in top-left SwiftUI coords).
    public static func angleDegrees(from center: CGPoint, to point: CGPoint) -> Double {
        let radians = atan2(Double(point.y - center.y), Double(point.x - center.x))
        return normalizedDegrees(radians * 180.0 / .pi)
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
    /// 360-degree clockwise/counter-clockwise rotation angle in degrees `[0, 360)`
    public var rotationDegrees: Double

    public init(
        id: UUID = UUID(),
        kind: EmbeddedMediaKind,
        docX: CGFloat = 48,
        docY: CGFloat = 140,
        width: CGFloat = 384,
        height: CGFloat = 216,
        rotationDegrees: Double = 0
    ) {
        self.id = id
        self.kind = kind
        self.docX = max(0, docX)
        self.docY = max(0, docY)
        self.width = min(max(width, 140), 960)
        self.height = min(max(height, 100), 720)
        self.rotationDegrees = CanvasRotationMath.normalizedDegrees(rotationDegrees)
    }

    /// Computes the NSTextContainer exclusion rectangle in document coordinates so typed text
    /// wraps 360° cleanly around this object (including rotated bounding boxes) without ever overlapping it.
    public func documentExclusionRect(
        textContainerInset: CGSize = CGSize(width: 24, height: 24),
        padding: CGFloat = 14
    ) -> CGRect {
        let radians = rotationDegrees * .pi / 180.0
        let cosA = abs(cos(radians))
        let sinA = abs(sin(radians))
        let rotW = width * cosA + height * sinA
        let rotH = width * sinA + height * cosA
        let centerX = docX + width / 2.0
        let centerY = docY + height / 2.0
        let minX = centerX - rotW / 2.0
        let minY = centerY - rotH / 2.0
        // Clamp the leading edges only: the trailing edges must not move when the object touches the
        // left or top border, or text wraps too far away from it.
        let x = max(0, minX - textContainerInset.width - padding)
        let y = max(0, minY - textContainerInset.height - padding)
        let right = minX + rotW - textContainerInset.width + padding
        let bottom = minY + rotH - textContainerInset.height + padding
        return CGRect(x: x, y: y, width: max(0, right - x), height: max(0, bottom - y))
    }
}
