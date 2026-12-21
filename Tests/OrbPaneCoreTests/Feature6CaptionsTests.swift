import XCTest
@testable import OrbPaneCore

private enum MockClientError: LocalizedError {
    case rateLimited(String)
    case serverError(String)

    var errorDescription: String? {
        switch self {
        case .rateLimited(let msg): return "HTTP 429: \(msg)"
        case .serverError(let msg): return "HTTP 503: \(msg)"
        }
    }
}

private final class MockCaptionClient: CaptionTranscriptionClient, @unchecked Sendable {
    var behaviorByKey: [String: Result<[CaptionSegment], Error>] = [:]
    var calledKeysInOrder: [String] = []

    func transcribe(
        audioFileURL: URL,
        durationSeconds: Double,
        slot: CaptionAPIKeySlot,
        apiKey: String
    ) async throws -> [CaptionSegment] {
        calledKeysInOrder.append(apiKey)
        if let outcome = behaviorByKey[apiKey] {
            return try outcome.get()
        }
        throw MockClientError.serverError("Unhandled mock key")
    }
}

final class Feature6CaptionsTests: XCTestCase {

    func testSRTAndVTTFormatting() {
        let segments = [
            CaptionSegment(startSeconds: 1.25, endSeconds: 4.5, text: "Hello from OrbPane."),
            CaptionSegment(startSeconds: 65.0, endSeconds: 70.125, text: "Second line of captions.")
        ]

        let srt = SRTFormatter.formatSRT(segments)
        XCTAssertTrue(srt.contains("1\n00:00:01,250 --> 00:00:04,500\nHello from OrbPane."))
        XCTAssertTrue(srt.contains("2\n00:01:05,000 --> 00:01:10,125\nSecond line of captions."))

        let vtt = SRTFormatter.formatVTT(segments)
        XCTAssertTrue(vtt.hasPrefix("WEBVTT\n\n"))
        XCTAssertTrue(vtt.contains("00:00:01.250 --> 00:00:04.500\nHello from OrbPane."))
    }

    func testTopToBottomPriorityFailoverAndKeyRedaction() async throws {
        let slot1 = CaptionAPIKeySlot(provider: .groqWhisper)
        let slot2 = CaptionAPIKeySlot(provider: .gemini)
        let slot3 = CaptionAPIKeySlot(provider: .openAI)

        let secret1 = "gsk_secret_key_one_12345"
        let secret2 = "AIza_secret_key_two_67890"
        let secret3 = "sk_secret_key_three_abcde"

        let keys: [UUID: String] = [
            slot1.id: secret1,
            slot2.id: secret2,
            slot3.id: secret3
        ]

        let mock = MockCaptionClient()
        mock.behaviorByKey[secret1] = .failure(MockClientError.rateLimited("Quota exceeded for \(secret1)"))
        mock.behaviorByKey[secret2] = .failure(MockClientError.serverError("Upstream 503"))
        mock.behaviorByKey[secret3] = .success([CaptionSegment(startSeconds: 0, endSeconds: 3, text: "Fallback succeeded")])

        let result = try await CaptionFailoverExecutor.runTopToBottom(
            audioFileURL: URL(fileURLWithPath: "/tmp/dummy.m4a"),
            durationSeconds: 3.0,
            slots: [slot1, slot2, slot3],
            consentGranted: true,
            keyLookup: { keys[$0] },
            client: mock
        )

        XCTAssertEqual(mock.calledKeysInOrder, [secret1, secret2, secret3])
        XCTAssertEqual(result.usedPriorityIndex, 2)
        XCTAssertEqual(result.usedProvider, .openAI)
        XCTAssertEqual(result.segments.first?.text, "Fallback succeeded")

        // Verify raw API key was redacted from attempt logs
        XCTAssertFalse(result.attempts[0].message.contains(secret1))
        XCTAssertTrue(result.attempts[0].message.contains("[REDACTED]"))
    }

    func testConsentGateBlocksUnconsentedTransmission() async {
        let slot = CaptionAPIKeySlot(provider: .groqWhisper)
        let mock = MockCaptionClient()

        do {
            _ = try await CaptionFailoverExecutor.runTopToBottom(
                audioFileURL: URL(fileURLWithPath: "/tmp/dummy.m4a"),
                durationSeconds: 2.0,
                slots: [slot],
                consentGranted: false,
                keyLookup: { _ in "some-key" },
                client: mock
            )
            XCTFail("Expected consentNotGranted error")
        } catch let err as CaptionFailoverError {
            XCTAssertEqual(err, .consentNotGranted)
            XCTAssertTrue(mock.calledKeysInOrder.isEmpty)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testEndpointURLSecurityValidation() {
        XCTAssertTrue(CaptionAPIKeySlot.isAllowedEndpointURL("https://api.groq.com/openai/v1/audio/transcriptions"))
        XCTAssertTrue(CaptionAPIKeySlot.isAllowedEndpointURL("http://127.0.0.1:8080/v1/audio/transcriptions"))
        XCTAssertTrue(CaptionAPIKeySlot.isAllowedEndpointURL("http://localhost:11434/v1/audio/transcriptions"))
        XCTAssertFalse(CaptionAPIKeySlot.isAllowedEndpointURL("http://insecure.example.com/v1/audio"))
        XCTAssertFalse(CaptionAPIKeySlot.isAllowedEndpointURL("ftp://example.com/file"))
    }

    func testGeminiDefaultModelAndLegacyMigration() {
        XCTAssertEqual(CaptionProviderKind.gemini.defaultModel, "gemini-3.5-flash-lite")

        let legacySlot = CaptionAPIKeySlot(provider: .gemini, modelName: "gemini-2.5-flash")
        XCTAssertEqual(legacySlot.resolvedModel, "gemini-3.5-flash-lite")

        let customGemini = CaptionAPIKeySlot(provider: .gemini, modelName: "gemini-3.5-flash")
        XCTAssertEqual(customGemini.resolvedModel, "gemini-3.5-flash")
    }

    func testAppSettingsNeverSerializesSecretKeys() throws {
        let settings = AppSettings(
            captionsEnabled: true,
            captionsConsentGranted: true,
            captionKeySlots: [
                CaptionAPIKeySlot(provider: .groqWhisper),
                CaptionAPIKeySlot(provider: .gemini)
            ]
        )
        let data = try JSONEncoder().encode(settings)
        let json = String(data: data, encoding: .utf8) ?? ""
        XCTAssertTrue(json.contains("captionKeySlots"))
        XCTAssertFalse(json.contains("apiKey"))
    }
}
