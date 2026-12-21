import XCTest
@testable import OrbPaneCore

final class Feature9ShortcutsAndUpdatesTests: XCTestCase {

    func testRectangleShapeNamingHasNoRoundedPhrase() {
        XCTAssertEqual(PiPShape.circle.displayTitle, "Circle")
        XCTAssertEqual(PiPShape.roundedRectangle.displayTitle, "Rectangle")
        for shape in PiPShape.allCases {
            XCTAssertFalse(shape.displayTitle.localizedCaseInsensitiveContains("Rounded"))
        }
    }

    func testShortcutMappingDefaultsAndMatching() {
        let table = ShortcutMappingTable()
        XCTAssertEqual(table.binding(for: .startStopRecording)?.formattedDisplay, "⇧ ⌘ R")
        XCTAssertEqual(table.binding(for: .selectCustomRegion)?.formattedDisplay, "⇧ ⌘ 4")

        let matched = table.actionMatching(keyCode: 15, modifiers: [.command, .shift])
        XCTAssertEqual(matched, .startStopRecording)

        // Plain key without modifiers must never trigger an app shortcut
        XCTAssertNil(table.actionMatching(keyCode: 15, modifiers: []))
    }

    func testShortcutConflictResolutionAndReset() {
        var table = ShortcutMappingTable()
        let cmdShiftR = ShortcutBinding(keyCode: 15, keyLabel: "R", modifiers: [.command, .shift])

        // Re-assigning Cmd+Shift+R to openStudioCanvas displaces startStopRecording
        let displaced = table.assign(cmdShiftR, to: .openStudioCanvas)
        XCTAssertEqual(displaced, .startStopRecording)
        XCTAssertNil(table.binding(for: .startStopRecording))
        XCTAssertEqual(table.binding(for: .openStudioCanvas), cmdShiftR)

        table.clear(action: .openStudioCanvas)
        XCTAssertNil(table.binding(for: .openStudioCanvas))

        table.resetToDefaults()
        XCTAssertEqual(table.binding(for: .startStopRecording), cmdShiftR)
        XCTAssertEqual(table.binding(for: .openStudioCanvas)?.keyLabel, "C")
    }
}
