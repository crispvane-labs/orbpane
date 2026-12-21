import XCTest
import CoreGraphics
@testable import OrbPaneCore

final class Feature7TextModeTests: XCTestCase {

    func testDynamicFontSizerShrinksMonotonicallyAsTextGrows() {
        let viewportHeight: CGFloat = 600

        // Empty text -> maxFontSize (112 pt)
        let emptySize = DynamicFontSizer.computeOptimalFontSize(
            textIsEmpty: true,
            availableHeight: viewportHeight
        ) { _ in 0 }
        XCTAssertEqual(emptySize, DynamicFontSizer.defaultMaxFontSize)

        // Short text: height grows roughly linearly with font size (e.g. 2 lines)
        let shortSize = DynamicFontSizer.computeOptimalFontSize(
            textIsEmpty: false,
            availableHeight: viewportHeight
        ) { fontSize in fontSize * 2.5 }
        XCTAssertEqual(shortSize, DynamicFontSizer.defaultMaxFontSize)

        // Medium text: needs ~12x fontSize height -> should fit around 50pt
        let mediumSize = DynamicFontSizer.computeOptimalFontSize(
            textIsEmpty: false,
            availableHeight: viewportHeight
        ) { fontSize in fontSize * 12.0 }
        XCTAssertEqual(mediumSize, 50.0, accuracy: 1.0)
        XCTAssertLessThan(mediumSize, shortSize)

        // Long text: overflows even at 18pt -> floors at minFontSize (18pt) so scrolling takes over
        let longSize = DynamicFontSizer.computeOptimalFontSize(
            textIsEmpty: false,
            availableHeight: viewportHeight
        ) { fontSize in fontSize * 60.0 }
        XCTAssertEqual(longSize, DynamicFontSizer.defaultMinFontSize)
        XCTAssertLessThan(longSize, mediumSize)
    }

    func testPiPExclusionRectCompensatesForVerticalScrolling() {
        let pipNorm = NormalizedPiPRect(x: 0.75, y: 0.70, width: 0.20, height: 0.20)
        let viewport = CGSize(width: 1000, height: 600)

        let atTop = PiPExclusionMath.documentExclusionRect(
            pipNormalized: pipNorm,
            viewportSize: viewport,
            scrollOffsetY: 0,
            textContainerInset: CGSize(width: 24, height: 24),
            padding: 16
        )

        let scrolledDown = PiPExclusionMath.documentExclusionRect(
            pipNormalized: pipNorm,
            viewportSize: viewport,
            scrollOffsetY: 350,
            textContainerInset: CGSize(width: 24, height: 24),
            padding: 16
        )

        // Scrolling downwards by 350pt shifts exclusion rect down by +350pt in document space
        // so the PiP bubble stays pinned at the exact same viewport position!
        XCTAssertEqual(scrolledDown.origin.x, atTop.origin.x, accuracy: 0.01)
        XCTAssertEqual(scrolledDown.origin.y - atTop.origin.y, 350.0, accuracy: 0.01)
        XCTAssertEqual(scrolledDown.width, atTop.width, accuracy: 0.01)
        XCTAssertEqual(scrolledDown.height, atTop.height, accuracy: 0.01)
    }

    func testMinFontSizeIs17AndOverflowDetectionGate() {
        XCTAssertEqual(DynamicFontSizer.defaultMinFontSize, 17.0)

        // Above 17 pt -> never considered overflow (Prev/Next stays hidden on first page)
        XCTAssertFalse(DynamicFontSizer.doesOverflowSinglePage(fontSize: 24.0, usedHeight: 620, availableHeight: 600))

        // At 17 pt and fitting within viewport -> no overflow (Prev/Next hidden)
        XCTAssertFalse(DynamicFontSizer.doesOverflowSinglePage(fontSize: 17.0, usedHeight: 598, availableHeight: 600))

        // At 17 pt and overflowing by 1+ lines -> overflow true (Prev/Next dynamically appear)
        XCTAssertTrue(DynamicFontSizer.doesOverflowSinglePage(fontSize: 17.0, usedHeight: 615, availableHeight: 600))
    }

    func testFontFamilyAndColorPresetsAvailable() {
        XCTAssertTrue(NoteFontFamily.allCases.contains(.systemSans))
        XCTAssertTrue(NoteFontFamily.allCases.contains(.serif))
        XCTAssertTrue(NoteFontFamily.allCases.contains(.monospace))

        let colorNames = NoteFontColorPresets.all.map(\.name)
        XCTAssertTrue(colorNames.contains("Auto Contrast"))
        XCTAssertTrue(colorNames.contains("Black"))
        XCTAssertTrue(colorNames.contains("White"))
        XCTAssertTrue(colorNames.contains("Blue"))
    }
}
