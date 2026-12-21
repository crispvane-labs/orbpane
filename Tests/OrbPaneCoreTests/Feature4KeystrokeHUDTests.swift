import XCTest
@testable import OrbPaneCore

final class Feature4KeystrokeHUDTests: XCTestCase {

    func testCanonicalModifierOrderAndKeyFormatting() {
        let allMods: KeystrokeModifiers = [.command, .shift, .option, .control]
        let tokens = KeystrokeFormatter.formatTokens(
            keyCode: 21,
            charactersIgnoringModifiers: "4",
            modifiers: allMods
        )
        XCTAssertEqual(tokens, ["⌃", "⌥", "⇧", "⌘", "4"])

        let cmdC = KeystrokeFormatter.formatTokens(
            keyCode: 8,
            charactersIgnoringModifiers: "c",
            modifiers: [.command]
        )
        XCTAssertEqual(cmdC, ["⌘", "C"])

        let space = KeystrokeFormatter.formatTokens(
            keyCode: 49,
            charactersIgnoringModifiers: " ",
            modifiers: [.command]
        )
        XCTAssertEqual(space, ["⌘", "Space"])

        let enter = KeystrokeFormatter.formatTokens(
            keyCode: 36,
            charactersIgnoringModifiers: "\r",
            modifiers: []
        )
        XCTAssertEqual(enter, ["↵"])
    }

    func testTwoSecondAutoFadeOpacityCurve() {
        let badge = KeystrokeBadge(tokens: ["⌘", "⇧", "4"], appearedAt: 100.0, duration: 2.0)

        // Full crisp opacity from 0.0s to 1.5s
        XCTAssertEqual(badge.opacity(at: 100.0), 1.0, accuracy: 0.001)
        XCTAssertEqual(badge.opacity(at: 101.0), 1.0, accuracy: 0.001)
        XCTAssertEqual(badge.opacity(at: 101.5), 1.0, accuracy: 0.001)

        // Smooth fade from 1.5s to 2.0s
        XCTAssertEqual(badge.opacity(at: 101.75), 0.5, accuracy: 0.001)

        // Completely gone at >= 2.0s
        XCTAssertEqual(badge.opacity(at: 102.0), 0.0, accuracy: 0.001)
        XCTAssertEqual(badge.opacity(at: 103.5), 0.0, accuracy: 0.001)
        XCTAssertTrue(badge.isExpired(at: 102.0))
    }

    func testHUDStatePruningAndReplacement() {
        var state = KeystrokeHUDState()
        XCTAssertNil(state.renderSnapshot(at: 10.0))

        state.record(tokens: ["⌘", "C"], at: 10.0, duration: 2.0)
        XCTAssertEqual(state.renderSnapshot(at: 10.5)?.tokens, ["⌘", "C"])
        XCTAssertEqual(state.renderSnapshot(at: 10.5)?.opacity ?? 0, 1.0, accuracy: 0.001)

        // New keystroke resets the 2.0s timer cleanly
        state.record(tokens: ["⌘", "V"], at: 11.2, duration: 2.0)
        XCTAssertEqual(state.renderSnapshot(at: 12.1)?.tokens, ["⌘", "V"])
        XCTAssertEqual(state.renderSnapshot(at: 12.1)?.opacity ?? 0, 1.0, accuracy: 0.001)

        // After 2.0s from 11.2 -> pruned cleanly
        state.pruneIfExpired(at: 13.2)
        XCTAssertNil(state.activeBadge)
        XCTAssertNil(state.renderSnapshot(at: 13.2))
    }
}
