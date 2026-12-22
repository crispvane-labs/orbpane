import XCTest
@testable import OrbPaneCore

final class Feature8MediaBackdropTests: XCTestCase {

    func testMediaClassificationForImagesVideosAndUnsupportedFiles() {
        let pngURL = URL(fileURLWithPath: "/tmp/slide.PNG")
        let heicURL = URL(fileURLWithPath: "/tmp/photo.heic")
        let mp4URL = URL(fileURLWithPath: "/tmp/demo.mp4")
        let movURL = URL(fileURLWithPath: "/tmp/clip.MOV")
        let mkvURL = URL(fileURLWithPath: "/tmp/recording.mkv")
        let webmURL = URL(fileURLWithPath: "/tmp/stream.webm")
        let aviURL = URL(fileURLWithPath: "/tmp/capture.avi")
        let mpegURL = URL(fileURLWithPath: "/tmp/reel.mpeg")
        let threeGpURL = URL(fileURLWithPath: "/tmp/mobile.3gp")
        let pdfURL = URL(fileURLWithPath: "/tmp/doc.pdf")
        let mp3URL = URL(fileURLWithPath: "/tmp/audio.mp3")

        XCTAssertEqual(CanvasMediaValidator.classify(url: pngURL), .image(pngURL))
        XCTAssertEqual(CanvasMediaValidator.classify(url: heicURL), .image(heicURL))
        XCTAssertEqual(CanvasMediaValidator.classify(url: mp4URL), .video(mp4URL))
        XCTAssertTrue(CanvasMediaValidator.classify(url: movURL).isVideo)
        XCTAssertTrue(CanvasMediaValidator.classify(url: mkvURL).isVideo)
        XCTAssertTrue(CanvasMediaValidator.classify(url: webmURL).isVideo)
        XCTAssertTrue(CanvasMediaValidator.classify(url: aviURL).isVideo)
        XCTAssertTrue(CanvasMediaValidator.classify(url: mpegURL).isVideo)
        XCTAssertTrue(CanvasMediaValidator.classify(url: threeGpURL).isVideo)
        XCTAssertEqual(CanvasMediaValidator.classify(url: pdfURL), .none)
        XCTAssertEqual(CanvasMediaValidator.classify(url: mp3URL), .none)
    }

    func testVideoTimestampFormatting() {
        XCTAssertEqual(CanvasMediaValidator.formatTime(0), "00:00")
        XCTAssertEqual(CanvasMediaValidator.formatTime(75.9), "01:15")
        XCTAssertEqual(CanvasMediaValidator.formatTime(600), "10:00")
        XCTAssertEqual(CanvasMediaValidator.formatTime(-5), "00:00")
        XCTAssertEqual(CanvasMediaValidator.formatTime(.nan), "00:00")
        XCTAssertEqual(CanvasMediaValidator.formatTime(.infinity), "00:00")
    }

    func testCanvasSecurityLimitCapsAt88ObjectsPerFunction() {
        XCTAssertEqual(CanvasSecurityLimits.maxObjectsPerFunction, 88)
        XCTAssertTrue(CanvasSecurityLimits.canInsert(currentCount: 0))
        XCTAssertTrue(CanvasSecurityLimits.canInsert(currentCount: 87))
        XCTAssertFalse(CanvasSecurityLimits.canInsert(currentCount: 88))
        XCTAssertFalse(CanvasSecurityLimits.canInsert(currentCount: 89))
        XCTAssertFalse(CanvasSecurityLimits.canInsert(currentCount: -1))
    }

    func testSlideDeckAddDeleteSelectAnd88SlideSecurityCap() {
        var deck = SlideDeckState()
        XCTAssertEqual(deck.slides.count, 1)
        XCTAssertEqual(deck.selectedIndex, 0)

        XCTAssertTrue(deck.addSlide())
        XCTAssertEqual(deck.slides.count, 2)
        XCTAssertEqual(deck.selectedIndex, 1)

        deck.selectSlide(at: 0)
        XCTAssertEqual(deck.selectedIndex, 0)

        deck.deleteCurrentSlide()
        XCTAssertEqual(deck.slides.count, 1)
        XCTAssertEqual(deck.selectedIndex, 0)

        // Deleting the last remaining slide resets it to a blank Slide 1
        deck.updateCurrentBackdrop(.image(URL(fileURLWithPath: "/tmp/a.png")))
        deck.deleteCurrentSlide()
        XCTAssertEqual(deck.slides.count, 1)
        XCTAssertEqual(deck.currentSlide.backdropKind, .none)

        // Adding up to default 888 slides succeeds; 889th is blocked
        XCTAssertEqual(CanvasSecurityLimits.defaultMaxSlidesLimit, 888)
        for _ in 1..<CanvasSecurityLimits.defaultMaxSlidesLimit {
            XCTAssertTrue(deck.addSlide())
        }
        XCTAssertEqual(deck.slides.count, 888)
        XCTAssertFalse(deck.addSlide())
        XCTAssertEqual(deck.slides.count, 888)

        // Custom user max slides limit (e.g. 5) is respected
        var smallDeck = SlideDeckState()
        for _ in 1..<5 {
            XCTAssertTrue(smallDeck.addSlide(maxLimit: 5))
        }
        XCTAssertEqual(smallDeck.slides.count, 5)
        XCTAssertFalse(smallDeck.addSlide(maxLimit: 5))
    }

    func testClickRing2SecondExpansionAndRecordingStartTimerOptions() {
        XCTAssertEqual(ClickRingAnimationMath.durationSeconds, 2.0)
        XCTAssertEqual(ClickRingAnimationMath.progress(elapsedSeconds: 0.0), 0.0)
        XCTAssertEqual(ClickRingAnimationMath.progress(elapsedSeconds: 1.0), 0.5)
        XCTAssertNil(ClickRingAnimationMath.progress(elapsedSeconds: 2.0))
        XCTAssertNil(ClickRingAnimationMath.progress(elapsedSeconds: -0.1))

        let startRing = ActiveClickRing(normalizedTopLeft: CGPoint(x: 0.5, y: 0.5), progress: 0.0)
        let midRing = ActiveClickRing(normalizedTopLeft: CGPoint(x: 0.5, y: 0.5), progress: 0.5)
        let endRing = ActiveClickRing(normalizedTopLeft: CGPoint(x: 0.5, y: 0.5), progress: 1.0)
        XCTAssertLessThan(startRing.radiusPixels(forVideoHeight: 1080), midRing.radiusPixels(forVideoHeight: 1080))
        XCTAssertLessThan(midRing.radiusPixels(forVideoHeight: 1080), endRing.radiusPixels(forVideoHeight: 1080))
        XCTAssertEqual(endRing.radiusPixels(forVideoHeight: 1080), 114.0, accuracy: 0.1)
        XCTAssertEqual(endRing.radiusPixels(forVideoHeight: 2160), 228.0, accuracy: 0.1)
        XCTAssertEqual(startRing.opacity, 1.0, accuracy: 0.001)
        XCTAssertEqual(endRing.opacity, 0.0, accuracy: 0.001)

        XCTAssertEqual(RecordingStartTimer.allCases.map(\.rawValue), [10])
        XCTAssertEqual(RecordingStartTimer.defaultCountdownSeconds, 3)
        XCTAssertEqual(AppSettings().effectiveRecordingCountdownSeconds, 3)
        XCTAssertEqual(AppSettings(useTenSecondTimer: true).effectiveRecordingCountdownSeconds, 10)
        XCTAssertEqual(CanvasArrowStyle.allCases, [.singleHead, .doubleHead])
        XCTAssertEqual(CanvasShapeKind.allCases, [.circle, .diamond, .rectangle, .triangle])

        // 360-degree clockwise and counter-clockwise rotation normalization
        XCTAssertEqual(CanvasRotationMath.normalizedDegrees(0), 0, accuracy: 0.001)
        XCTAssertEqual(CanvasRotationMath.normalizedDegrees(375), 15, accuracy: 0.001)
        XCTAssertEqual(CanvasRotationMath.normalizedDegrees(-15), 345, accuracy: 0.001)
        XCTAssertEqual(CanvasRotationMath.normalizedDegrees(-360), 0, accuracy: 0.001)

        // Shape text cavity bounds stay inside shape border and scale when shape is enlarged/shrunk
        let smallSize = CGSize(width: 180, height: 150)
        let largeSize = CGSize(width: 480, height: 360)
        for kind in CanvasShapeKind.allCases {
            let smallCavity = kind.textCavityRect(in: smallSize)
            let largeCavity = kind.textCavityRect(in: largeSize)
            XCTAssertTrue(CGRect(origin: .zero, size: smallSize).contains(smallCavity))
            XCTAssertTrue(CGRect(origin: .zero, size: largeSize).contains(largeCavity))
            XCTAssertGreaterThan(largeCavity.width, smallCavity.width)
            XCTAssertGreaterThan(largeCavity.height, smallCavity.height)
        }
    }

    func testWindowListFormatterSortsAlphabeticallyAndDisambiguatesIdenticalLabels() {
        let raw = [
            RawWindowDescriptor(id: 10, appName: "Finder", title: ""),
            RawWindowDescriptor(id: 20, appName: "Finder", title: ""),
            RawWindowDescriptor(id: 30, appName: "Claude", title: "Notes"),
            RawWindowDescriptor(id: 40, appName: "Finder", title: "Downloads"),
            RawWindowDescriptor(id: 50, appName: "App Store", title: "App Store")
        ]
        let formatted = WindowListFormatter.formatAndSort(raw)
        XCTAssertEqual(
            formatted.map(\.displayLabel),
            [
                "App Store",
                "Claude — Notes",
                "Finder 1",
                "Finder 2",
                "Finder — Downloads"
            ]
        )
    }

    func testCaptionAPIKeySlotLabelPersistenceAndProviderInference() throws {
        XCTAssertEqual(CaptionProviderKind.infer(fromAPIKey: "AIzaSyTestKey123"), .gemini)
        XCTAssertEqual(CaptionProviderKind.infer(fromAPIKey: "gsk_testGroqKey123"), .groqWhisper)
        XCTAssertEqual(CaptionProviderKind.infer(fromAPIKey: "sk-testOpenAIKey123"), .openAI)
        XCTAssertEqual(CaptionProviderKind.infer(fromAPIKey: "", label: "My Groq Backup", fallback: .gemini), .groqWhisper)
        XCTAssertEqual(CaptionProviderKind.infer(fromAPIKey: "", label: "Work Gemini", fallback: .groqWhisper), .gemini)

        // Backwards-compatible decode when legacy JSON has no "label" field
        let legacyJSON = """
        {
            "id": "00000000-0000-0000-0000-000000000001",
            "provider": "gemini",
            "customEndpointURL": "",
            "modelName": "gemini-3.5-flash-lite",
            "isEnabled": true
        }
        """.data(using: .utf8)!
        let decodedLegacy = try JSONDecoder().decode(CaptionAPIKeySlot.self, from: legacyJSON)
        XCTAssertEqual(decodedLegacy.label, "")
        XCTAssertEqual(decodedLegacy.provider, .gemini)

        // Round-trip with custom user label
        let labeled = CaptionAPIKeySlot(label: "Personal Gemini Free", provider: .gemini)
        let encoded = try JSONEncoder().encode(labeled)
        let decodedLabeled = try JSONDecoder().decode(CaptionAPIKeySlot.self, from: encoded)
        XCTAssertEqual(decodedLabeled.label, "Personal Gemini Free")
    }

    func testDrawingDataDefaultsAndLayerOrderReordering() {
        var drawing = CanvasDrawingData()
        XCTAssertTrue(drawing.isFrameVisible)
        XCTAssertTrue(drawing.strokes.isEmpty)

        let stroke = CanvasDrawingStroke(
            points: [CanvasDrawingPoint(x: 0.1, y: 0.2), CanvasDrawingPoint(x: 0.8, y: 0.9)],
            lineWidth: 5.0,
            colorHex: "#FF3B30"
        )
        drawing.strokes.append(stroke)
        drawing.isFrameVisible = false
        XCTAssertEqual(drawing.strokes.count, 1)
        XCTAssertFalse(drawing.isFrameVisible)

        let objA = CanvasEmbeddedObject(kind: .line)
        let objB = CanvasEmbeddedObject(kind: .drawing(drawing))
        let objC = CanvasEmbeddedObject(kind: .textbox(text: "Top"))
        let initial = [objA, objB, objC]

        // Send to Frontmost: B -> [A, C, B]
        let front = CanvasLayerOrderMath.reorder(initial, id: objB.id, action: .sendToFrontmost)
        XCTAssertEqual(front.map(\.id), [objA.id, objC.id, objB.id])

        // Bring to Bottom: B from [A, C, B] -> [B, A, C]
        let bottom = CanvasLayerOrderMath.reorder(front, id: objB.id, action: .bringToBottom)
        XCTAssertEqual(bottom.map(\.id), [objB.id, objA.id, objC.id])

        // One Step Forward: B from [B, A, C] -> [A, B, C]
        let stepFwd = CanvasLayerOrderMath.reorder(bottom, id: objB.id, action: .oneStepForward)
        XCTAssertEqual(stepFwd.map(\.id), [objA.id, objB.id, objC.id])

        // One Step Backwards: B from [A, B, C] -> [B, A, C]
        let stepBack = CanvasLayerOrderMath.reorder(stepFwd, id: objB.id, action: .oneStepBackwards)
        XCTAssertEqual(stepBack.map(\.id), [objB.id, objA.id, objC.id])
    }

    func testTextboxBorderVisibilityShapeFillAndRotatedExclusionRect() {
        var borders = CanvasTextboxBorderVisibility.all
        XCTAssertTrue(borders.showTop && borders.showBottom && borders.showLeft && borders.showRight)
        XCTAssertFalse(borders.allHidden)

        borders.showTop = false
        XCTAssertFalse(borders.showTop)
        XCTAssertFalse(borders.allHidden)

        borders.toggleAllBorders()
        XCTAssertTrue(borders.allHidden)

        borders.toggleAllBorders()
        XCTAssertTrue(borders.showTop && borders.showBottom && borders.showLeft && borders.showRight)

        let shapeObj = CanvasEmbeddedObject(kind: .shape(kind: .circle, text: "Hi", isFilled: true), docX: 200, docY: 200, width: 200, height: 100, rotationDegrees: 90)
        if case .shape(_, _, let isFilled) = shapeObj.kind {
            XCTAssertTrue(isFilled)
        } else {
            XCTFail("Expected shape kind")
        }
        // Rotated 90°: 200x100 bounding box swaps width & height to 100x200 (+ padding)
        let excl = shapeObj.documentExclusionRect(textContainerInset: .zero, padding: 10)
        XCTAssertEqual(excl.width, 120, accuracy: 0.5)
        XCTAssertEqual(excl.height, 220, accuracy: 0.5)
    }

    func testRecordingFileSizeAndDurationLimitDefaultsAndConversion() throws {
        let defaults = AppSettings()
        XCTAssertTrue(defaults.pipEnabled)
        XCTAssertNil(defaults.maxRecordingFileSizeBytes)
        XCTAssertNil(defaults.maxRecordingDurationSeconds)

        let mbCap = AppSettings(maxRecordingFileSizeValue: 250, maxRecordingFileSizeUnit: .megabytes, maxRecordingDurationMinutes: 15)
        XCTAssertEqual(mbCap.maxRecordingFileSizeBytes, 250 * 1_048_576)
        XCTAssertEqual(mbCap.maxRecordingDurationSeconds, 900)

        let gbCap = AppSettings(maxRecordingFileSizeValue: 2, maxRecordingFileSizeUnit: .gigabytes, maxRecordingDurationMinutes: 60)
        XCTAssertEqual(gbCap.maxRecordingFileSizeBytes, 2 * 1_073_741_824)
        XCTAssertEqual(gbCap.maxRecordingDurationSeconds, 3_600)

        let encoded = try JSONEncoder().encode(gbCap)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: encoded)
        XCTAssertEqual(decoded.maxRecordingFileSizeValue, 2)
        XCTAssertEqual(decoded.maxRecordingFileSizeUnit, .gigabytes)
        XCTAssertEqual(decoded.maxRecordingDurationMinutes, 60)
    }

    func testShiftedNumberShortcutsFormatUnshiftedDigitsNotSymbols() {
        // macOS NSEvent.charactersIgnoringModifiers returns "$" for ⌘⇧4 and "&" for ⌘⇧7
        let cmdShift4 = KeystrokeFormatter.formatTokens(
            keyCode: 21,
            charactersIgnoringModifiers: "$",
            modifiers: [.command, .shift]
        )
        XCTAssertEqual(cmdShift4, ["⇧", "⌘", "4"])

        let cmdShift7 = KeystrokeFormatter.formatTokens(
            keyCode: 26,
            charactersIgnoringModifiers: "&",
            modifiers: [.command, .shift]
        )
        XCTAssertEqual(cmdShift7, ["⇧", "⌘", "7"])

        let cmdShift1 = KeystrokeFormatter.formatTokens(
            keyCode: 18,
            charactersIgnoringModifiers: "!",
            modifiers: [.command, .shift]
        )
        XCTAssertEqual(cmdShift1, ["⇧", "⌘", "1"])
    }
}
