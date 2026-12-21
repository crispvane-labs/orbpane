import XCTest
import CoreGraphics
@testable import OrbPaneCore

final class Feature3PointerTests: XCTestCase {

    func testRGBAColorHexParsingAndContrastingOutline() {
        let black = RGBAColor(hex: "#000000")
        XCTAssertNotNil(black)
        XCTAssertEqual(black?.hexString, "#000000")
        XCTAssertEqual(black?.contrastingOutline.hexString, "#FFFFFF")

        let white = RGBAColor(hex: "FFFFFF")
        XCTAssertNotNil(white)
        XCTAssertEqual(white?.hexString, "#FFFFFF")
        XCTAssertEqual(white?.contrastingOutline.hexString, "#000000")

        let yellow = RGBAColor(hex: "#FFD60A")
        XCTAssertNotNil(yellow)
        XCTAssertEqual(yellow?.contrastingOutline.hexString, "#000000")

        let blue = RGBAColor(hex: "#007AFF")
        XCTAssertNotNil(blue)
        XCTAssertEqual(blue?.contrastingOutline.hexString, "#FFFFFF")

        XCTAssertNil(RGBAColor(hex: "not-a-color"))
        XCTAssertNil(RGBAColor(hex: "#123"))
    }

    func testPointerCoordinateMappingInsideAndOutsideBounds() {
        let captureRect = CGRect(x: 100, y: 200, width: 1000, height: 500)

        // Exact center -> (0.5, 0.5)
        let center = PointerCoordinateMapper.normalizedTopLeftPoint(
            mouseGlobalLocation: CGPoint(x: 600, y: 450),
            captureGlobalRect: captureRect
        )
        XCTAssertEqual(center?.x ?? -1, 0.5, accuracy: 0.001)
        XCTAssertEqual(center?.y ?? -1, 0.5, accuracy: 0.001)

        // Top-left corner in AppKit (x = 100, y = 699.9) -> normalized near (0.0, 0.0)
        let topLeft = PointerCoordinateMapper.normalizedTopLeftPoint(
            mouseGlobalLocation: CGPoint(x: 100, y: 699.9),
            captureGlobalRect: captureRect
        )
        XCTAssertEqual(topLeft?.x ?? -1, 0.0, accuracy: 0.01)
        XCTAssertEqual(topLeft?.y ?? -1, 0.0, accuracy: 0.01)

        // Outside capture rect -> nil
        let outside = PointerCoordinateMapper.normalizedTopLeftPoint(
            mouseGlobalLocation: CGPoint(x: 50, y: 450),
            captureGlobalRect: captureRect
        )
        XCTAssertNil(outside)
    }

    func testCoreImagePixelPointConversion() {
        let videoSize = CGSize(width: 1920, height: 1080)
        // Top-left (0, 0) in normalized space -> (0, 1080) in CoreImage Y-up coordinates
        let topLeft = PointerCoordinateMapper.coreImagePixelPoint(
            normalizedTopLeft: CGPoint(x: 0.0, y: 0.0),
            videoSize: videoSize
        )
        XCTAssertEqual(topLeft.x, 0)
        XCTAssertEqual(topLeft.y, 1080)

        // Bottom-right (1, 1) -> (1920, 0)
        let bottomRight = PointerCoordinateMapper.coreImagePixelPoint(
            normalizedTopLeft: CGPoint(x: 1.0, y: 1.0),
            videoSize: videoSize
        )
        XCTAssertEqual(bottomRight.x, 1920)
        XCTAssertEqual(bottomRight.y, 0)
    }

    func testColorPresetsIncludeRequiredColors() {
        let names = ColorPresets.virtualPointer.map(\.name)
        XCTAssertTrue(names.contains("Black"))
        XCTAssertTrue(names.contains("White"))
        XCTAssertTrue(names.contains("Yellow"))
        XCTAssertTrue(names.contains("Blue"))
        XCTAssertTrue(names.contains("Red"))

        let outlineNames = ColorPresets.virtualPointerOutline.map(\.name)
        XCTAssertTrue(outlineNames.contains("Auto Contrast"))
        XCTAssertTrue(outlineNames.contains("Black"))
        XCTAssertTrue(outlineNames.contains("White"))
        XCTAssertTrue(outlineNames.contains("Yellow"))
    }
}
