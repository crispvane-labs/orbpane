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
}
