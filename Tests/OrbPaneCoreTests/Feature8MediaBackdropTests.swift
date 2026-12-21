import XCTest
@testable import OrbPaneCore

final class Feature8MediaBackdropTests: XCTestCase {

    func testMediaClassificationForImagesVideosAndUnsupportedFiles() {
        let pngURL = URL(fileURLWithPath: "/tmp/slide.PNG")
        let heicURL = URL(fileURLWithPath: "/tmp/photo.heic")
        let mp4URL = URL(fileURLWithPath: "/tmp/demo.mp4")
        let movURL = URL(fileURLWithPath: "/tmp/clip.MOV")
        let pdfURL = URL(fileURLWithPath: "/tmp/doc.pdf")

        XCTAssertEqual(CanvasMediaValidator.classify(url: pngURL), .image(pngURL))
        XCTAssertEqual(CanvasMediaValidator.classify(url: heicURL), .image(heicURL))
        XCTAssertEqual(CanvasMediaValidator.classify(url: mp4URL), .video(mp4URL))
        XCTAssertTrue(CanvasMediaValidator.classify(url: movURL).isVideo)
        XCTAssertEqual(CanvasMediaValidator.classify(url: pdfURL), .none)
    }

    func testVideoTimestampFormatting() {
        XCTAssertEqual(CanvasMediaValidator.formatTime(0), "00:00")
        XCTAssertEqual(CanvasMediaValidator.formatTime(75.9), "01:15")
        XCTAssertEqual(CanvasMediaValidator.formatTime(600), "10:00")
        XCTAssertEqual(CanvasMediaValidator.formatTime(-5), "00:00")
        XCTAssertEqual(CanvasMediaValidator.formatTime(.nan), "00:00")
        XCTAssertEqual(CanvasMediaValidator.formatTime(.infinity), "00:00")
    }
}
