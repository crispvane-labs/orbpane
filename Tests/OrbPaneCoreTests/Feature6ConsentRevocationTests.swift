import XCTest
@testable import OrbPaneCore

private enum MockFailoverError: Error {
    case unavailable
}

private actor ConsentSequence {
    private var values: [Bool]
    init(_ values: [Bool]) { self.values = values }
    func next() -> Bool {
        guard !values.isEmpty else { return false }
        return values.removeFirst()
    }
}

private actor AttemptRecorder {
    private var keys: [String] = []
    func record(_ key: String) { keys.append(key) }
    func all() -> [String] { keys }
}

private struct ConsentRevocationTestClient: CaptionTranscriptionClient {
    let recorder: AttemptRecorder
    func transcribe(
        audioFileURL: URL,
        durationSeconds: Double,
        slot: CaptionAPIKeySlot,
        apiKey: String
    ) async throws -> [CaptionSegment] {
        await recorder.record(apiKey)
        if apiKey == "primary" {
            throw MockFailoverError.unavailable
        }
        return [CaptionSegment(startSeconds: 0, endSeconds: 1, text: "ok")]
    }
}

final class Feature6ConsentRevocationTests: XCTestCase {
    func testConsentRevocationStopsBeforeNextProviderAttempt() async {
        let first = CaptionAPIKeySlot(provider: .groqWhisper)
        let second = CaptionAPIKeySlot(provider: .gemini)
        let consent = ConsentSequence([true, false])
        let recorder = AttemptRecorder()

        do {
            _ = try await CaptionFailoverExecutor.runTopToBottom(
                audioFileURL: URL(fileURLWithPath: "unused.m4a"),
                durationSeconds: 2,
                slots: [first, second],
                consentGranted: true,
                keyLookup: { id in id == first.id ? "primary" : "secondary" },
                client: ConsentRevocationTestClient(recorder: recorder),
                isConsentCurrent: { await consent.next() }
            )
            XCTFail("Expected consentNotGranted error")
        } catch let error as CaptionFailoverError {
            XCTAssertEqual(error, .consentNotGranted)
            let calls = await recorder.all()
            XCTAssertEqual(calls, ["primary"])
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testEndpointURLBlocksMetadataHostsAndCredentials() {
        XCTAssertTrue(CaptionAPIKeySlot.isAllowedEndpointURL("https://api.groq.com/openai/v1/audio/transcriptions"))
        XCTAssertTrue(CaptionAPIKeySlot.isAllowedEndpointURL("http://127.0.0.1:11434/v1/audio/transcriptions"))
        XCTAssertTrue(CaptionAPIKeySlot.isAllowedEndpointURL("http://localhost:8080/v1/audio/transcriptions"))
        XCTAssertFalse(CaptionAPIKeySlot.isAllowedEndpointURL("https://169.254.169.254/latest/meta-data"))
        XCTAssertFalse(CaptionAPIKeySlot.isAllowedEndpointURL("https://metadata.google.internal/computeMetadata/v1/"))
        XCTAssertFalse(CaptionAPIKeySlot.isAllowedEndpointURL("https://user:pass@api.groq.com/openai/v1/audio/transcriptions"))
        XCTAssertFalse(CaptionAPIKeySlot.isAllowedEndpointURL("http://api.groq.com/openai/v1/audio/transcriptions"))
    }
}
