import XCTest
import CoreGraphics
@testable import OrbPaneCore

final class Feature5PiPTests: XCTestCase {

    func testNormalizedPiPRectClamping() {
        let tiny = NormalizedPiPRect(x: -1.0, y: 2.0, width: 0.01, height: 0.01)
        XCTAssertEqual(tiny.width, 0.08, accuracy: 0.001)
        XCTAssertEqual(tiny.height, 0.08, accuracy: 0.001)
        XCTAssertEqual(tiny.x, 0.0, accuracy: 0.001)
        XCTAssertEqual(tiny.y, 0.92, accuracy: 0.001)

        let huge = NormalizedPiPRect(x: 0.9, y: 0.9, width: 0.95, height: 0.95)
        XCTAssertEqual(huge.width, 0.60, accuracy: 0.001)
        XCTAssertEqual(huge.height, 0.60, accuracy: 0.001)
        XCTAssertEqual(huge.x, 0.40, accuracy: 0.001)
        XCTAssertEqual(huge.y, 0.40, accuracy: 0.001)
    }

    func testCoreImageRectMappingFor1080pAnd4K() {
        let norm = NormalizedPiPRect(x: 0.75, y: 0.50, width: 0.20, height: 0.25)
        let hd = PiPGeometryMath.coreImageRect(normalized: norm, videoSize: CGSize(width: 1920, height: 1080))
        XCTAssertEqual(hd.origin.x, 1440)
        XCTAssertEqual(hd.width, 384)
        XCTAssertEqual(hd.height, 270)
        // yFromTop = 540, height = 270 -> yFromBottom = 1080 - 540 - 270 = 270
        XCTAssertEqual(hd.origin.y, 270)

        let uhd = PiPGeometryMath.coreImageRect(normalized: norm, videoSize: CGSize(width: 3840, height: 2160))
        XCTAssertEqual(uhd.origin.x, 2880)
        XCTAssertEqual(uhd.origin.y, 540)
        XCTAssertEqual(uhd.width, 768)
        XCTAssertEqual(uhd.height, 540)
    }

    func testAppKitScreenRectRoundTrip() {
        let screen = CGRect(x: 0, y: 0, width: 1500, height: 1000)
        let original = NormalizedPiPRect(x: 0.10, y: 0.20, width: 0.20, height: 0.20)
        let appKitRect = PiPGeometryMath.appKitScreenRect(normalized: original, screenFrame: screen)
        XCTAssertEqual(appKitRect.origin.x, 150)
        XCTAssertEqual(appKitRect.origin.y, 600) // 1000 - 200 - 200
        XCTAssertEqual(appKitRect.width, 300)
        XCTAssertEqual(appKitRect.height, 200)

        let roundTrip = PiPGeometryMath.normalizedRect(fromAppKitWindowFrame: appKitRect, screenFrame: screen)
        XCTAssertEqual(roundTrip.x, 0.10, accuracy: 0.005)
        XCTAssertEqual(roundTrip.y, 0.20, accuracy: 0.005)
        XCTAssertEqual(roundTrip.width, 0.20, accuracy: 0.005)
        XCTAssertEqual(roundTrip.height, 0.20, accuracy: 0.005)
    }

    func testPiPSolidColorPresetsContainRequiredColors() {
        let names = PiPSolidColorPresets.all.map(\.name)
        XCTAssertTrue(names.contains("Black"))
        XCTAssertTrue(names.contains("White"))
        XCTAssertTrue(names.contains("Blue"))
        for preset in PiPSolidColorPresets.all {
            XCTAssertNotNil(RGBAColor(hex: preset.hex))
        }
    }

    func testBoundedPiPAutoBottomRightAndStrictContainerClamping() {
        let norm = NormalizedPiPRect(x: 0.10, y: 0.10, width: 0.20, height: 0.25)

        // Default (not custom positioned): anchors to bottom-right and tracks container resizes
        let largeBox = PiPGeometryMath.boundedFrame(
            in: CGSize(width: 1000, height: 600),
            normalized: norm,
            isCustomPositioned: false,
            margin: 16,
            minSide: 84
        )
        XCTAssertEqual(largeBox.maxX, 984, accuracy: 0.5)
        XCTAssertEqual(largeBox.maxY, 584, accuracy: 0.5)

        let smallerBox = PiPGeometryMath.boundedFrame(
            in: CGSize(width: 400, height: 300),
            normalized: norm,
            isCustomPositioned: false,
            margin: 16,
            minSide: 84
        )
        XCTAssertEqual(smallerBox.maxX, 384, accuracy: 0.5)
        XCTAssertEqual(smallerBox.maxY, 284, accuracy: 0.5)
        XCTAssertLessThan(smallerBox.origin.x, largeBox.origin.x)

        // Custom positioned: strictly clamped inside container (never allowed outside)
        let clamped = PiPGeometryMath.clampedOrigin(
            proposedX: 9999,
            proposedY: -50,
            bubbleSide: 120,
            containerSize: CGSize(width: 500, height: 400)
        )
        XCTAssertEqual(clamped.x, 380, accuracy: 0.01)
        XCTAssertEqual(clamped.y, 0, accuracy: 0.01)
    }
}
