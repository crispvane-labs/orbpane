import Foundation
import OrbPaneCore

public enum YouTubeSearchError: LocalizedError {
    case emptyQuery
    case networkFailed(String)
    case noResults

    public var errorDescription: String? {
        switch self {
        case .emptyQuery: return "Enter keywords or a YouTube URL."
        case .networkFailed(let msg): return "YouTube search failed: \(msg)"
        case .noResults: return "No YouTube videos found for those keywords."
        }
    }
}

public enum YouTubeSearchService {
    public static func search(query: String) async throws -> [YouTubeSearchResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw YouTubeSearchError.emptyQuery
        }

        // If user pasted a direct YouTube URL into the search box, resolve it immediately
        if let direct = YouTubeURLParser.parse(trimmed) {
            return [
                YouTubeSearchResult(
                    videoID: direct.videoID,
                    title: "YouTube Video (\(direct.videoID))",
                    channel: "Direct Link",
                    duration: ""
                )
            ]
        }

        guard let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://www.youtube.com/results?search_query=\(encoded)") else {
            throw YouTubeSearchError.networkFailed("Invalid search query.")
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15",
            forHTTPHeaderField: "User-Agent"
        )
        request.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")

        let data: Data
        do {
            let (respData, _) = try await URLSession.shared.data(for: request)
            data = respData
        } catch {
            throw YouTubeSearchError.networkFailed(error.localizedDescription)
        }

        guard let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw YouTubeSearchError.noResults
        }

        let parsed = YouTubeSearchParser.parseResults(fromHTML: html, limit: 12)
        if parsed.isEmpty {
            throw YouTubeSearchError.noResults
        }
        return parsed
    }
}
