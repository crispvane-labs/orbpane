import XCTest
import CoreGraphics
@testable import OrbPaneCore

final class Feature9ShortcutsAndUpdatesTests: XCTestCase {

    func testRectangleShapeNamingHasNoRoundedPhrase() {
        XCTAssertEqual(PiPShape.circle.displayTitle, "Circle")
        XCTAssertEqual(PiPShape.roundedRectangle.displayTitle, "Rectangle")
        for shape in PiPShape.allCases {
            XCTAssertFalse(shape.displayTitle.localizedCaseInsensitiveContains("Rounded"))
        }
    }

    func testDefaultMasterSettingsHasNoShortcutsAssigned() {
        let table = ShortcutMappingTable()
        XCTAssertTrue(table.bindings.isEmpty, "Default master settings must have zero shortcut keys assigned")
        for action in OrbPaneShortcutAction.allCases {
            XCTAssertNil(table.binding(for: action))
        }
        XCTAssertNil(table.actionMatching(keyCode: 15, modifiers: [.command, .shift]))
    }

    func testShortcutAssignmentConflictResolutionAndNotePagingActions() {
        var table = ShortcutMappingTable()
        let cmdUp = ShortcutBinding(keyCode: 126, keyLabel: "↑", modifiers: [.command, .shift])
        let cmdDown = ShortcutBinding(keyCode: 125, keyLabel: "↓", modifiers: [.command, .shift])

        XCTAssertNil(table.assign(cmdUp, to: .notePagePrevious))
        XCTAssertNil(table.assign(cmdDown, to: .notePageNext))
        XCTAssertEqual(table.actionMatching(keyCode: 126, modifiers: [.command, .shift]), .notePagePrevious)
        XCTAssertEqual(table.actionMatching(keyCode: 125, modifiers: [.command, .shift]), .notePageNext)

        // Conflict resolution: assigning cmdUp to startStopRecording displaces notePagePrevious
        let displaced = table.assign(cmdUp, to: .startStopRecording)
        XCTAssertEqual(displaced, .notePagePrevious)
        XCTAssertNil(table.binding(for: .notePagePrevious))
        XCTAssertEqual(table.binding(for: .startStopRecording), cmdUp)

        // Reset clears all shortcuts back to unassigned default
        table.resetToDefaults()
        XCTAssertTrue(table.bindings.isEmpty)
    }

    func testNotePageScrollMathPreservesOverlapAndNeverSkipsLines() {
        let viewportHeight: CGFloat = 600
        let documentHeight: CGFloat = 1800
        let overlap: CGFloat = 60

        // Page down from 0 -> 540 (60pt overlap so bottom lines stay visible at top of next page)
        let page2 = NotePageScrollMath.nextPageOffsetY(
            currentOffsetY: 0,
            viewportHeight: viewportHeight,
            documentHeight: documentHeight,
            overlapMargin: overlap
        )
        XCTAssertEqual(page2, 540, accuracy: 0.01)

        // Page down again -> 1080
        let page3 = NotePageScrollMath.nextPageOffsetY(
            currentOffsetY: page2,
            viewportHeight: viewportHeight,
            documentHeight: documentHeight,
            overlapMargin: overlap
        )
        XCTAssertEqual(page3, 1080, accuracy: 0.01)

        // Page down again -> clamped to maxOffset (1800 - 600 = 1200)
        let pageEnd = NotePageScrollMath.nextPageOffsetY(
            currentOffsetY: page3,
            viewportHeight: viewportHeight,
            documentHeight: documentHeight,
            overlapMargin: overlap
        )
        XCTAssertEqual(pageEnd, 1200, accuracy: 0.01)

        // Page up from 540 -> back to 0
        let backToTop = NotePageScrollMath.previousPageOffsetY(
            currentOffsetY: page2,
            viewportHeight: viewportHeight,
            documentHeight: documentHeight,
            overlapMargin: overlap
        )
        XCTAssertEqual(backToTop, 0, accuracy: 0.01)
    }
}
