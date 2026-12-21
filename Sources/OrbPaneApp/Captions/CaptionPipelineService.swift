import Foundation
import AVFoundation
import OrbPaneCore

public enum CaptionHTTPSClientError: LocalizedError {
    case invalidEndpoint
    case httpError(Int, String)
    case emptyResponse
    case audioExtractionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidEndpoint: return "Invalid provider endpoint URL."
        case .httpError(let code, let detail): return "HTTP \(code): \(detail)"
        case .emptyResponse: return "Provider returned an empty transcription."
        case .audioExtractionFailed(let msg): return "Could not extract audio track: \(msg)"
        }
    }
}

public final class URLSessionCaptionClient: CaptionTranscriptionClient, @unchecked Sendable {
    private let session: URLSession

    public init(timeoutSeconds: TimeInterval = 45) {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeoutSeconds
        config.timeoutIntervalForResource = timeoutSeconds * 2
        self.session = URLSession(configuration: config)
    }

    public func transcribe(
        audioFileURL: URL,
        durationSeconds: Double,
        slot: CaptionAPIKeySlot,
        apiKey: String
    ) async throws -> [CaptionSegment] {
        switch slot.provider {
        case .gemini:
            return try await transcribeWithGemini(
                audioFileURL: audioFileURL,
                durationSeconds: durationSeconds,
                model: slot.resolvedModel,
                apiKey: apiKey
            )
        case .groqWhisper, .openAI, .customOpenAICompatible:
            return try await transcribeWithWhisperCompatible(
                audioFileURL: audioFileURL,
                durationSeconds: durationSeconds,
                endpoint: slot.resolvedEndpointURL,
                model: slot.resolvedModel,
                apiKey: apiKey
            )
        }
    }

    private func transcribeWithWhisperCompatible(
        audioFileURL: URL,
        durationSeconds: Double,
        endpoint: String,
        model: String,
        apiKey: String
    ) async throws -> [CaptionSegment] {
        guard let url = URL(string: endpoint) else {
            throw CaptionHTTPSClientError.invalidEndpoint
        }
        let audioData = try Data(contentsOf: audioFileURL)
        let boundary = "OrbPaneBoundary-\(UUID().uuidString)"

        var body = Data()
        func appendField(_ name: String, value: String) {
            body.append(Data("--\(boundary)\r\n".utf8))
            body.append(Data("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".utf8))
            body.append(Data("\(value)\r\n".utf8))
        }

        appendField("model", value: model)
        appendField("response_format", value: "verbose_json")

        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"file\"; filename=\"audio.m4a\"\r\n".utf8))
        body.append(Data("Content-Type: audio/mp4\r\n\r\n".utf8))
        body.append(audioData)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw CaptionHTTPSClientError.emptyResponse
        }
        guard (200...299).contains(http.statusCode) else {
            let preview = String(data: data.prefix(200), encoding: .utf8) ?? "Request failed"
            throw CaptionHTTPSClientError.httpError(http.statusCode, preview)
        }

        struct WhisperVerboseResponse: Decodable {
            struct Seg: Decodable {
                let start: Double
                let end: Double
                let text: String
            }
            let text: String?
            let segments: [Seg]?
        }

        if let decoded = try? JSONDecoder().decode(WhisperVerboseResponse.self, from: data) {
            if let segs = decoded.segments, !segs.isEmpty {
                return segs.map { CaptionSegment(startSeconds: $0.start, endSeconds: $0.end, text: $0.text) }
            }
            if let plain = decoded.text, !plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return SRTFormatter.segmentsFromPlainText(plain, totalDuration: durationSeconds)
            }
        }
        throw CaptionHTTPSClientError.emptyResponse
    }

    private func transcribeWithGemini(
        audioFileURL: URL,
        durationSeconds: Double,
        model: String,
        apiKey: String
    ) async throws -> [CaptionSegment] {
        let candidateModels: [String]
        if model == "gemini-3.5-flash-lite" {
            candidateModels = ["gemini-3.5-flash-lite", "gemini-3.5-flash"]
        } else {
            candidateModels = [model, "gemini-3.5-flash-lite", "gemini-3.5-flash"]
        }

        var lastError: Error = CaptionHTTPSClientError.emptyResponse
        for candidate in candidateModels {
            do {
                return try await sendGeminiRequest(
                    audioFileURL: audioFileURL,
                    durationSeconds: durationSeconds,
                    model: candidate,
                    apiKey: apiKey
                )
            } catch CaptionHTTPSClientError.httpError(let code, let detail) where code == 404 {
                lastError = CaptionHTTPSClientError.httpError(code, detail)
                continue
            } catch {
                throw error
            }
        }
        throw lastError
    }

    private func sendGeminiRequest(
        audioFileURL: URL,
        durationSeconds: Double,
        model: String,
        apiKey: String
    ) async throws -> [CaptionSegment] {
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent") else {
            throw CaptionHTTPSClientError.invalidEndpoint
        }
        let audioBase64 = try Data(contentsOf: audioFileURL).base64EncodedString()
        let payload: [String: Any] = [
            "contents": [[
                "parts": [
                    ["text": "Transcribe the spoken audio accurately as clean plain text with punctuation. Output only the transcript text."],
                    ["inline_data": ["mime_type": "audio/mp4", "data": audioBase64]]
                ]
            ]]
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw CaptionHTTPSClientError.emptyResponse
        }
        guard (200...299).contains(http.statusCode) else {
            let preview = String(data: data.prefix(200), encoding: .utf8) ?? "Request failed"
            throw CaptionHTTPSClientError.httpError(http.statusCode, preview)
        }

        struct GeminiResponse: Decodable {
            struct Candidate: Decodable {
                struct Content: Decodable {
                    struct Part: Decodable { let text: String? }
                    let parts: [Part]?
                }
                let content: Content?
            }
            let candidates: [Candidate]?
        }

        let decoded = try JSONDecoder().decode(GeminiResponse.self, from: data)
        let text = decoded.candidates?.first?.content?.parts?.compactMap(\.text).joined(separator: " ") ?? ""
        let segments = SRTFormatter.segmentsFromPlainText(text, totalDuration: durationSeconds)
        guard !segments.isEmpty else {
            throw CaptionHTTPSClientError.emptyResponse
        }
        return segments
    }
}

public enum CaptionAudioExtractor {
    /// Extracts the audio track from a recorded `.mp4` into a temporary `.m4a` file.
    public static func extractM4A(from videoURL: URL) async throws -> (audioURL: URL, durationSeconds: Double) {
        let asset = AVURLAsset(url: videoURL)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        guard !audioTracks.isEmpty else {
            throw CaptionHTTPSClientError.audioExtractionFailed("Recording has no audio track. Enable Microphone or System Audio.")
        }
        let duration = try await asset.load(.duration)
        let durationSeconds = max(CMTimeGetSeconds(duration), 1.0)

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("orbpane-caption-\(UUID().uuidString).m4a")
        if FileManager.default.fileExists(atPath: tempURL.path) {
            try? FileManager.default.removeItem(at: tempURL)
        }

        guard let exportSession = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw CaptionHTTPSClientError.audioExtractionFailed("AVAssetExportSession unavailable.")
        }
        try await exportSession.export(to: tempURL, as: .m4a)
        return (tempURL, durationSeconds)
    }
}
