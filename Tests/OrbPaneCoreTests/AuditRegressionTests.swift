import XCTest
@testable import OrbPaneCore

/// Regression tests for issues found in the 1.0.0 cross-AI audit. IDs refer to the audit report.
final class AuditRegressionTests: XCTestCase {

    private func settingsJSON(_ settings: AppSettings = AppSettings()) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(settings)) as? [String: Any])
    }

    private func decodeSettings(_ object: [String: Any]) throws -> AppSettings {
        try JSONDecoder().decode(AppSettings.self, from: JSONSerialization.data(withJSONObject: object))
    }

    // MARK: Settings persistence

    func testSettingsSurviveMissingAndUnreadableFields() throws {
        let slot = CaptionAPIKeySlot(label: "Mine", provider: .gemini)
        var json = try settingsJSON(AppSettings(captureMode: .appWindow, youtubeResolution: .uhd4K, captionKeySlots: [slot]))
        json.removeValue(forKey: "maxSlidesLimit")
        json["pipShape"] = "hexagon"
        let decoded = try decodeSettings(json)
        XCTAssertEqual(decoded.captureMode, .appWindow)
        XCTAssertEqual(decoded.youtubeResolution, .uhd4K)
        XCTAssertEqual(decoded.captionKeySlots, [slot])
        XCTAssertEqual(decoded.maxSlidesLimit, CanvasSecurityLimits.defaultMaxSlidesLimit)
        XCTAssertEqual(decoded.pipShape, .circle)
    }

    func testSettingsRoundTripAndClampPersistedValues() throws {
        let original = AppSettings(recordMicrophone: false, virtualPointerScale: 3, pipIsCustomPositioned: true, captionsEnabled: true)
        XCTAssertEqual(try decodeSettings(settingsJSON(original)), original)

        var json = try settingsJSON()
        json["youtubeFrameRate"] = 0
        json["maxSlidesLimit"] = 1_000_000_000
        json["virtualPointerScale"] = 900
        let decoded = try decodeSettings(json)
        XCTAssertEqual(decoded.youtubeFrameRate, 30)
        XCTAssertEqual(decoded.maxSlidesLimit, 99_999)
        XCTAssertEqual(decoded.virtualPointerScale, 4)
    }

    func testMissingConsentNeverDecodesAsGranted() throws {
        var json = try settingsJSON(AppSettings(captionsEnabled: true, captionsConsentGranted: true))
        json.removeValue(forKey: "captionsConsentGranted")
        XCTAssertFalse(try decodeSettings(json).captionsConsentGranted)
    }

    // MARK: Captions

    func testHostileCaptionTimestampsDoNotTrap() {
        let segments = [
            CaptionSegment(startSeconds: 1e300, endSeconds: 1e300, text: "huge"),
            CaptionSegment(startSeconds: .nan, endSeconds: .infinity, text: "nan"),
            CaptionSegment(startSeconds: -5, endSeconds: -1, text: "negative")
        ]
        let srt = SRTFormatter.formatSRT(segments)
        XCTAssertTrue(srt.contains("99:59:59,999 --> 99:59:59,999"))
        XCTAssertTrue(srt.contains("00:00:00,000 --> 00:00:00,100\nnan"))
        XCTAssertEqual(SRTFormatter.formatTimestamp(.infinity, separator: "."), "00:00:00.000")
    }

    func testConsentTextNamesDataAndEveryRecipient() {
        let text = CaptionConsentDisclosure.text(for: [
            CaptionAPIKeySlot(provider: .groqWhisper), CaptionAPIKeySlot(provider: .gemini)
        ])
        for expected in ["audio track", "api.groq.com", "generativelanguage.googleapis.com", "Google (Gemini)", "Groq (Whisper)", "OpenAI (Whisper)", "revoke"] {
            XCTAssertTrue(text.contains(expected), expected)
        }
        // A key whose format is not recognized must still show where it would be sent.
        XCTAssertEqual(CaptionAPIKeySlot(provider: .openAI).recipientDisclosure, "OpenAI (Whisper) — api.openai.com")
    }

    // MARK: Keystroke HUD privacy

    func testKeystrokeHUDNeverShowsTypedText() {
        func shown(_ code: UInt16, _ mods: KeystrokeModifiers, secure: Bool = false) -> Bool {
            KeystrokePrivacyFilter.mayDisplay(keyCode: code, modifiers: mods, isSecureInputActive: secure)
        }
        XCTAssertFalse(shown(0, []))                 // a
        XCTAssertFalse(shown(0, [.shift]))           // A
        XCTAssertFalse(shown(37, [.option]))         // @ on some layouts
        XCTAssertFalse(shown(49, []))                // space
        XCTAssertTrue(shown(8, [.command]))          // ⌘C
        XCTAssertTrue(shown(8, [.control, .shift]))
        XCTAssertTrue(shown(53, []))                 // Esc
        XCTAssertTrue(shown(123, [.option]))         // ⌥←
        XCTAssertFalse(shown(8, [.command], secure: true))
    }

    // MARK: Recording timing

    func testPacerRepeatsFramesOnlyWhileContentIsStill() {
        var pacer = VideoFramePacer(frameRate: 30)
        XCTAssertNil(pacer.repeatPTS(arrivalClock: 10))
        pacer.noteRealFrame(pts: 100, arrival: 10)
        pacer.noteAppended(pts: 100)
        XCTAssertNil(pacer.repeatPTS(arrivalClock: 10.034))

        // Ten still seconds at a 30 Hz tick must give about 300 strictly increasing frames.
        var count = 0
        var previous = 100.0
        for tick in 1...300 {
            guard let pts = pacer.repeatPTS(arrivalClock: 10 + Double(tick) / 30.0) else { continue }
            XCTAssertTrue(pacer.canAppend(pts: pts))
            XCTAssertGreaterThan(pts, previous)
            previous = pts
            pacer.noteAppended(pts: pts)
            count += 1
        }
        XCTAssertGreaterThanOrEqual(count, 298)
        XCTAssertEqual(previous, 110, accuracy: 0.05)

        // A real frame stamped before the last repeated frame must be refused, not appended.
        XCTAssertFalse(pacer.canAppend(pts: previous - 0.01))
        XCTAssertFalse(pacer.canAppend(pts: previous))
        XCTAssertTrue(pacer.canAppend(pts: previous + 0.02))
    }

    func testLateMicrophoneKeepsItsRealPosition() {
        // Session starts at 100; a Bluetooth mic delivers its first buffer 0.9 s later on the same clock.
        XCTAssertEqual(AudioClockAlignment.offset(firstAudioPTS: 100.9, timelineNow: 100.93), 0)
        // Same clock, mic permission answered 8 s in.
        XCTAssertEqual(AudioClockAlignment.offset(firstAudioPTS: 108, timelineNow: 108.05), 0)
        // Unrelated clock: rebased to the arrival position, not to the session start.
        let offset = AudioClockAlignment.offset(firstAudioPTS: 5_000, timelineNow: 102)
        XCTAssertEqual(5_000 - offset, 102, accuracy: 0.0001)
    }

    func testStreamSizeMatchesSourceAspectSoPointerMappingIsExact() {
        let target = CGSize(width: 1920, height: 1080)
        for source in [CGSize(width: 1512, height: 982), CGSize(width: 1920, height: 1080), CGSize(width: 400, height: 900), CGSize(width: 3440, height: 1440)] {
            let size = CaptureRegionMath.streamPixelSize(sourceSize: source, into: target)
            XCTAssertEqual(size.width % 2, 0)
            XCTAssertEqual(size.height % 2, 0)
            XCTAssertLessThanOrEqual(size.width, 1920)
            XCTAssertLessThanOrEqual(size.height, 1080)
            XCTAssertEqual(Double(size.width) / Double(size.height), source.width / source.height, accuracy: 0.01)
        }
    }

    // MARK: Studio Canvas

    func testBackdropCapIsDerivedFromDeckAndCannotBeReset() {
        let url = URL(fileURLWithPath: "/tmp/a.png")
        var deck = SlideDeckState()
        for index in 0..<88 {
            if index > 0 { XCTAssertTrue(deck.addSlide()) }
            XCTAssertTrue(deck.canPlaceBackdropOnCurrentSlide())
            deck.updateCurrentBackdrop(.image(url))
        }
        XCTAssertEqual(deck.backdropCount, 88)
        XCTAssertTrue(deck.canPlaceBackdropOnCurrentSlide(), "replacing is allowed at the cap")
        XCTAssertTrue(deck.addSlide())
        XCTAssertFalse(deck.canPlaceBackdropOnCurrentSlide())

        // Clearing or deleting one slide frees exactly one place, never all 88.
        deck.selectSlide(at: 0)
        deck.updateCurrentBackdrop(.none)
        XCTAssertEqual(deck.backdropCount, 87)
        deck.selectSlide(at: 1)
        deck.deleteCurrentSlide()
        XCTAssertEqual(deck.backdropCount, 86)
    }

    func testExclusionRectKeepsTrailingEdgeWhenObjectTouchesTheBorder() {
        let object = CanvasEmbeddedObject(kind: .line, docX: 0, docY: 0, width: 200, height: 100)
        let rect = object.documentExclusionRect(textContainerInset: CGSize(width: 24, height: 24), padding: 16)
        XCTAssertEqual(rect.minX, 0)
        XCTAssertEqual(rect.maxX, 192, accuracy: 0.01)
        XCTAssertEqual(rect.maxY, 92, accuracy: 0.01)
    }

    // MARK: YouTube input handling

    func testYouTubeHostAndIDValidation() {
        XCTAssertNil(YouTubeURLParser.parse("https://youtube.com.evil.example/watch?v=dQw4w9WgXcQ"))
        XCTAssertNil(YouTubeURLParser.parse("https://notyoutube.com/watch?v=dQw4w9WgXcQ"))
        XCTAssertNil(YouTubeURLParser.parse("https://www.youtube.com/watch?v=%C3%A9%C3%A9%C3%A9%C3%A9%C3%A9%C3%A9%C3%A9%C3%A9%C3%A9%C3%A9%C3%A9"))
        XCTAssertNotNil(YouTubeURLParser.parse("m.youtube.com/watch?v=dQw4w9WgXcQ"))
        XCTAssertNotNil(YouTubeURLParser.parse("https://www.youtube-nocookie.com/embed/dQw4w9WgXcQ"))

        let hostile = "var ytInitialData = {\"a\":[{\"videoRenderer\":{\"videoId\":\"\\\"><script>x\"}}]};</script>"
        XCTAssertTrue(YouTubeSearchParser.parseResults(fromHTML: hostile).isEmpty)
    }

    func testYouTubeSearchQueryCannotInjectParameters() {
        let url = YouTubeSearchURLBuilder.url(forQuery: "R&B sp=x #1 C++")
        XCTAssertEqual(url?.absoluteString, "https://www.youtube.com/results?search_query=R%26B%20sp%3Dx%20%231%20C%2B%2B")
    }

    // MARK: Keystroke HUD caption non-overlap & persistence

    func testKeystrokeHUDNeverOverlapsCaptionBoxBand() {
        let canvases = [
            CGSize(width: 3840, height: 2160),
            CGSize(width: 1920, height: 1080),
            CGSize(width: 1280, height: 720)
        ]
        for canvas in canvases {
            let badge = CGSize(width: 240, height: 80)
            let captionBand = KeystrokeHUDPlacementMath.captionReservedBandInCoreImage(canvasSize: canvas)
            // Even if normalizedY requests bottom-most 0.99, HUD must stay strictly above caption band
            let bottomOrigin = KeystrokeHUDPlacementMath.captionSafeOriginInCoreImage(
                normalizedX: 0.5,
                normalizedY: 0.99,
                badgeSize: badge,
                canvasSize: canvas,
                margin: 16
            )
            let hudRect = CGRect(origin: bottomOrigin, size: badge)
            XCTAssertFalse(hudRect.intersects(captionBand), "Keystroke HUD must never overlap caption box band")
            XCTAssertGreaterThanOrEqual(hudRect.minY, captionBand.maxY)
        }
    }

    func testKeystrokeHUDNormalizedPositionPersistsInSettings() throws {
        var settings = AppSettings()
        settings.keystrokeHUDNormalizedX = 0.25
        settings.keystrokeHUDNormalizedY = 0.18
        settings.keystrokeHUDDisplayID = 42
        settings.keystrokeHUDScale = 1.65
        settings.pipNormalizedX = 0.12
        settings.pipNormalizedY = 0.22
        settings.pipNormalizedWidth = 0.30
        settings.pipNormalizedHeight = 0.30
        settings.pipIsCustomPositioned = true
        settings.pipDisplayID = 77
        settings.menuBarWidgetNormalizedX = 0.82
        settings.menuBarWidgetNormalizedY = 0.96
        settings.menuBarWidgetDisplayID = 99
        settings.menuBarWidgetWidth = 260
        settings.menuBarWidgetHeight = 36
        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: data)
        XCTAssertEqual(decoded.keystrokeHUDNormalizedX, 0.25, accuracy: 0.0001)
        XCTAssertEqual(decoded.keystrokeHUDNormalizedY, 0.18, accuracy: 0.0001)
        XCTAssertEqual(decoded.keystrokeHUDDisplayID, 42)
        XCTAssertEqual(decoded.keystrokeHUDScale, 1.65, accuracy: 0.0001)
        XCTAssertEqual(decoded.pipNormalizedX, 0.12, accuracy: 0.0001)
        XCTAssertEqual(decoded.pipNormalizedY, 0.22, accuracy: 0.0001)
        XCTAssertEqual(decoded.pipNormalizedWidth, 0.30, accuracy: 0.0001)
        XCTAssertEqual(decoded.pipNormalizedHeight, 0.30, accuracy: 0.0001)
        XCTAssertTrue(decoded.pipIsCustomPositioned)
        XCTAssertEqual(decoded.pipDisplayID, 77)
        XCTAssertEqual(decoded.menuBarWidgetNormalizedX ?? -1, 0.82, accuracy: 0.0001)
        XCTAssertEqual(decoded.menuBarWidgetNormalizedY ?? -1, 0.96, accuracy: 0.0001)
        XCTAssertEqual(decoded.menuBarWidgetDisplayID, 99)
        XCTAssertEqual(decoded.menuBarWidgetWidth, 260, accuracy: 0.01)
        XCTAssertEqual(decoded.menuBarWidgetHeight, 36, accuracy: 0.01)
    }
}
