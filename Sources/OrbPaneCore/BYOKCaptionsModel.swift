import Foundation

public enum CaptionProviderKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case gemini
    case groqWhisper
    case openAI
    case customOpenAICompatible

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .gemini: return "Google Gemini (Free / Paid)"
        case .groqWhisper: return "Groq Whisper (Free Tier)"
        case .openAI: return "OpenAI Whisper"
        case .customOpenAICompatible: return "Custom OpenAI-Compatible"
        }
    }

    public var defaultModel: String {
        switch self {
        case .gemini: return "gemini-3.5-flash-lite"
        case .groqWhisper: return "whisper-large-v3-turbo"
        case .openAI: return "whisper-1"
        case .customOpenAICompatible: return "whisper-1"
        }
    }

    public var defaultEndpointURL: String {
        switch self {
        case .gemini: return "https://generativelanguage.googleapis.com/v1beta"
        case .groqWhisper: return "https://api.groq.com/openai/v1/audio/transcriptions"
        case .openAI: return "https://api.openai.com/v1/audio/transcriptions"
        case .customOpenAICompatible: return "https://api.example.com/v1/audio/transcriptions"
        }
    }

    /// Automatically infers the caption provider from the API key prefix or user label
    /// when the Provider dropdown is hidden.
    public static func infer(
        fromAPIKey rawKey: String,
        label: String = "",
        fallback: CaptionProviderKind = .gemini
    ) -> CaptionProviderKind {
        let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if key.hasPrefix("AIza") {
            return .gemini
        }
        if key.hasPrefix("gsk_") {
            return .groqWhisper
        }
        if key.hasPrefix("sk-") {
            return .openAI
        }
        let lowerLabel = label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lowerLabel.contains("gemini") || lowerLabel.contains("google") {
            return .gemini
        }
        if lowerLabel.contains("groq") {
            return .groqWhisper
        }
        if lowerLabel.contains("openai") || lowerLabel.contains("whisper") {
            return .openAI
        }
        return fallback
    }
}

/// Non-secret metadata for a BYOK API key slot. The actual secret API key is NEVER
/// stored in this struct or in UserDefaults — it lives strictly in macOS Keychain keyed by `id`.
public struct CaptionAPIKeySlot: Codable, Equatable, Identifiable, Sendable {
    public static let defaultPrimaryID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!

    public let id: UUID
    public var label: String
    public var provider: CaptionProviderKind
    public var customEndpointURL: String
    public var modelName: String
    public var isEnabled: Bool

    public init(
        id: UUID = UUID(),
        label: String = "",
        provider: CaptionProviderKind = .groqWhisper,
        customEndpointURL: String = "",
        modelName: String = "",
        isEnabled: Bool = true
    ) {
        self.id = id
        self.label = label
        self.provider = provider
        self.customEndpointURL = customEndpointURL
        self.modelName = modelName.isEmpty ? provider.defaultModel : modelName
        self.isEnabled = isEnabled
    }

    enum CodingKeys: String, CodingKey {
        case id
        case label
        case provider
        case customEndpointURL
        case modelName
        case isEnabled
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(UUID.self, forKey: .id)
        self.label = try container.decodeIfPresent(String.self, forKey: .label) ?? ""
        self.provider = try container.decodeIfPresent(CaptionProviderKind.self, forKey: .provider) ?? .gemini
        self.customEndpointURL = try container.decodeIfPresent(String.self, forKey: .customEndpointURL) ?? ""
        self.modelName = try container.decodeIfPresent(String.self, forKey: .modelName) ?? self.provider.defaultModel
        self.isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
    }

    public var resolvedEndpointURL: String {
        let trimmed = customEndpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if provider == .customOpenAICompatible, !trimmed.isEmpty {
            return trimmed
        }
        return provider.defaultEndpointURL
    }

    public var resolvedModel: String {
        let trimmed = modelName.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return provider.defaultModel
        }
        // Automatically migrate retired Gemini model IDs stored in earlier settings
        if provider == .gemini {
            let lower = trimmed.lowercased()
            if lower == "gemini-2.5-flash" || lower.hasPrefix("gemini-1.5") || lower.hasPrefix("gemini-2.0") {
                return provider.defaultModel
            }
        }
        return trimmed
    }

    /// Validates that custom endpoints use HTTPS (or loopback 127.0.0.1 / localhost for local runtimes).
    public static func isAllowedEndpointURL(_ urlString: String) -> Bool {
        guard let url = URL(string: urlString), let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased() else {
            return false
        }
        if scheme == "https" {
            return true
        }
        if scheme == "http" && (host == "127.0.0.1" || host == "localhost") {
            return true
        }
        return false
    }
}

public struct CaptionSegment: Equatable, Sendable {
    public let startSeconds: Double
    public let endSeconds: Double
    public let text: String

    public init(startSeconds: Double, endSeconds: Double, text: String) {
        self.startSeconds = max(0, startSeconds)
        self.endSeconds = max(self.startSeconds + 0.1, endSeconds)
        self.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public enum SRTFormatter {
    public static func formatSRT(_ segments: [CaptionSegment]) -> String {
        let valid = segments.filter { !$0.text.isEmpty }
        return valid.enumerated().map { idx, seg in
            """
            \(idx + 1)
            \(formatTimestamp(seg.startSeconds, separator: ",")) --> \(formatTimestamp(seg.endSeconds, separator: ","))
            \(seg.text)
            """
        }.joined(separator: "\n\n") + (valid.isEmpty ? "" : "\n")
    }

    public static func formatVTT(_ segments: [CaptionSegment]) -> String {
        let valid = segments.filter { !$0.text.isEmpty }
        let body = valid.map { seg in
            """
            \(formatTimestamp(seg.startSeconds, separator: ".")) --> \(formatTimestamp(seg.endSeconds, separator: "."))
            \(seg.text)
            """
        }.joined(separator: "\n\n")
        return body.isEmpty ? "WEBVTT\n" : "WEBVTT\n\n\(body)\n"
    }

    public static func formatTimestamp(_ seconds: Double, separator: String) -> String {
        let clamped = max(0, seconds)
        let totalMillis = Int((clamped * 1000.0).rounded())
        let hours = totalMillis / 3_600_000
        let minutes = (totalMillis % 3_600_000) / 60_000
        let secs = (totalMillis % 60_000) / 1000
        let millis = totalMillis % 1000
        return String(format: "%02d:%02d:%02d%@%03d", hours, minutes, secs, separator, millis)
    }

    /// Fallback parser when a model returns plain transcript text without timestamps.
    public static func segmentsFromPlainText(_ text: String, totalDuration: Double) -> [CaptionSegment] {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return [] }
        let words = cleaned.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return [] }

        let chunkSize = 12
        var chunks: [String] = []
        var i = 0
        while i < words.count {
            let end = min(i + chunkSize, words.count)
            chunks.append(words[i..<end].joined(separator: " "))
            i = end
        }
        let dur = max(totalDuration, Double(chunks.count) * 2.5)
        let slice = dur / Double(chunks.count)
        return chunks.enumerated().map { idx, line in
            CaptionSegment(
                startSeconds: Double(idx) * slice,
                endSeconds: Double(idx + 1) * slice,
                text: line
            )
        }
    }
}

public protocol CaptionTranscriptionClient: Sendable {
    func transcribe(
        audioFileURL: URL,
        durationSeconds: Double,
        slot: CaptionAPIKeySlot,
        apiKey: String
    ) async throws -> [CaptionSegment]
}

public struct CaptionFailoverAttempt: Equatable, Sendable {
    public let priorityIndex: Int
    public let provider: CaptionProviderKind
    public let succeeded: Bool
    public let message: String

    public init(priorityIndex: Int, provider: CaptionProviderKind, succeeded: Bool, message: String) {
        self.priorityIndex = priorityIndex
        self.provider = provider
        self.succeeded = succeeded
        self.message = message
    }
}

public struct CaptionFailoverResult: Equatable, Sendable {
    public let segments: [CaptionSegment]
    public let usedPriorityIndex: Int
    public let usedProvider: CaptionProviderKind
    public let attempts: [CaptionFailoverAttempt]
}

public enum CaptionFailoverError: LocalizedError, Equatable {
    case consentNotGranted
    case noConfiguredKeys
    case allKeysFailed([CaptionFailoverAttempt])

    public var errorDescription: String? {
        switch self {
        case .consentNotGranted:
            return "Explicit opt-in consent is required in Settings before sending audio to a third-party AI API."
        case .noConfiguredKeys:
            return "No active AI API keys configured. Open Settings → AI Captions and add at least one key."
        case .allKeysFailed(let attempts):
            let summary = attempts.map { "#\($0.priorityIndex + 1) (\($0.provider.displayTitle)): \($0.message)" }.joined(separator: " | ")
            return "All configured AI caption keys failed top-to-bottom: \(summary)"
        }
    }
}

public enum CaptionFailoverExecutor {
    /// Iterates through configured BYOK API key slots strictly top-to-bottom (priority 0, 1, 2...).
    /// Never includes raw API keys in any log or error message.
    public static func runTopToBottom(
        audioFileURL: URL,
        durationSeconds: Double,
        slots: [CaptionAPIKeySlot],
        consentGranted: Bool,
        keyLookup: @Sendable (UUID) -> String?,
        client: any CaptionTranscriptionClient
    ) async throws -> CaptionFailoverResult {
        guard consentGranted else {
            throw CaptionFailoverError.consentNotGranted
        }

        var attempts: [CaptionFailoverAttempt] = []
        var hadAnyRunnableSlot = false

        for (index, slot) in slots.enumerated() {
            guard slot.isEnabled else { continue }
            guard let rawKey = keyLookup(slot.id)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !rawKey.isEmpty else {
                continue
            }
            hadAnyRunnableSlot = true

            guard CaptionAPIKeySlot.isAllowedEndpointURL(slot.resolvedEndpointURL) else {
                attempts.append(CaptionFailoverAttempt(
                    priorityIndex: index,
                    provider: slot.provider,
                    succeeded: false,
                    message: "Blocked insecure non-HTTPS endpoint URL"
                ))
                continue
            }

            do {
                let segments = try await client.transcribe(
                    audioFileURL: audioFileURL,
                    durationSeconds: durationSeconds,
                    slot: slot,
                    apiKey: rawKey
                )
                attempts.append(CaptionFailoverAttempt(
                    priorityIndex: index,
                    provider: slot.provider,
                    succeeded: true,
                    message: "Transcribed \(segments.count) segment(s)"
                ))
                return CaptionFailoverResult(
                    segments: segments,
                    usedPriorityIndex: index,
                    usedProvider: slot.provider,
                    attempts: attempts
                )
            } catch {
                // Sanitize error message so a raw key can never leak into logs
                let sanitized = error.localizedDescription.replacingOccurrences(of: rawKey, with: "[REDACTED]")
                attempts.append(CaptionFailoverAttempt(
                    priorityIndex: index,
                    provider: slot.provider,
                    succeeded: false,
                    message: sanitized
                ))
            }
        }

        if !hadAnyRunnableSlot {
            throw CaptionFailoverError.noConfiguredKeys
        }
        throw CaptionFailoverError.allKeysFailed(attempts)
    }
}
