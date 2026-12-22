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
    private static let maxResponseBytes = 8_000_000

    /// Ephemeral: YouTube's cookies and responses are never written to disk or reused between launches.
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        return URLSession(configuration: config)
    }()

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

        guard let url = YouTubeSearchURLBuilder.url(forQuery: trimmed) else {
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
            let (respData, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200...299).contains(status) else {
                throw YouTubeSearchError.networkFailed("HTTP \(status)")
            }
            guard respData.count <= maxResponseBytes else {
                throw YouTubeSearchError.networkFailed("Unexpectedly large response.")
            }
            data = respData
        } catch let error as YouTubeSearchError {
            throw error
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
