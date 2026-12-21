import XCTest
@testable import OrbPaneCore

final class Feature1CoreTests: XCTestCase {

    func testDefaultSettingsInvariants() {
        let defaults = AppSettings()
        XCTAssertEqual(defaults.appearanceMode, .auto)
        XCTAssertEqual(defaults.captureMode, .fullScreen)
        XCTAssertEqual(defaults.youtubeResolution, .hd1080p)
        XCTAssertTrue(defaults.recordSystemAudio)
        XCTAssertTrue(defaults.recordMicrophone)
        XCTAssertEqual(defaults.keystrokeHUDFadeSeconds, 2.0, accuracy: 0.001)
        XCTAssertFalse(defaults.captionsEnabled, "AI Captions must default to OFF per Apple Guideline 5.1.2(i)")
        XCTAssertFalse(defaults.captionsConsentGranted)
    }

    func testYouTubeResolutionDimensions() {
        XCTAssertEqual(YouTubeResolution.uhd4K.width, 3840)
        XCTAssertEqual(YouTubeResolution.uhd4K.height, 2160)
        XCTAssertEqual(YouTubeResolution.hd1080p.width, 1920)
        XCTAssertEqual(YouTubeResolution.hd1080p.height, 1080)
        XCTAssertEqual(YouTubeResolution.hd720p.width, 1280)
        XCTAssertEqual(YouTubeResolution.hd720p.height, 720)
    }

    func testPointerScaleAndPiPClamping() {
        let clamped = AppSettings(
            virtualPointerScale: 99.0,
            pipNormalizedX: -5.0,
            pipNormalizedY: 2.0,
            pipNormalizedWidth: 0.01,
            pipNormalizedHeight: 5.0
        )
        XCTAssertEqual(clamped.virtualPointerScale, 4.0)
        XCTAssertEqual(clamped.pipNormalizedX, 0.0)
        XCTAssertEqual(clamped.pipNormalizedY, 0.95)
        XCTAssertEqual(clamped.pipNormalizedWidth, 0.08)
        XCTAssertEqual(clamped.pipNormalizedHeight, 0.6)
    }

    @MainActor
    func testSettingsStorePersistenceAndCorruptRecovery() {
        let suiteName = "com.crispvanelabs.orbpane.tests.\(UUID().uuidString)"
        guard let testDefaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Failed to create ephemeral UserDefaults suite")
            return
        }
        defer { testDefaults.removePersistentDomain(forName: suiteName) }

        let store = AppSettingsStore(defaults: testDefaults, storageKey: "testSettings")
        store.settings.appearanceMode = .dark
        store.settings.captureMode = .customRegion
        store.settings.youtubeResolution = .uhd4K
        store.settings.canvasMode = .textMode
        store.settings.captionsEnabled = true

        let reloaded = AppSettingsStore(defaults: testDefaults, storageKey: "testSettings")
        XCTAssertEqual(reloaded.settings.appearanceMode, .dark)
        XCTAssertEqual(reloaded.settings.captureMode, .customRegion)
        XCTAssertEqual(reloaded.settings.youtubeResolution, .uhd4K)
        XCTAssertEqual(reloaded.settings.canvasMode, .textMode)
        XCTAssertTrue(reloaded.settings.captionsEnabled)

        // Simulate corrupted JSON data
        testDefaults.set(Data("{invalid-json".utf8), forKey: "testSettings")
        let recovered = AppSettingsStore(defaults: testDefaults, storageKey: "testSettings")
        XCTAssertEqual(recovered.settings, AppSettings())
    }

    func testButtonTickPrefixFormatting() {
        XCTAssertEqual(ButtonTitleFormatter.format("Auto mode", isActiveOrPressed: false), "Auto mode")
        XCTAssertEqual(ButtonTitleFormatter.format("Auto mode", isActiveOrPressed: true), "✓ Auto mode")
        XCTAssertEqual(ButtonTitleFormatter.format("✓ Auto mode", isActiveOrPressed: true), "✓ Auto mode")
    }

    func testMenuBarHeadersAreSortedAlphabetically() {
        let headers = MenuBarCatalog.alphabetizedHeaderTitles
        let sorted = headers.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        XCTAssertEqual(headers, sorted)
        XCTAssertEqual(headers, ["Edit", "File", "Help", "Settings", "View", "Window"])
    }

    func testHelpTopicsAreAlphabeticalAndCompliant() {
        let titles = HelpTopic.sortedMenuTopics.map(\.menuTitle)
        let sorted = titles.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        XCTAssertEqual(titles, sorted)
        XCTAssertEqual(titles, [
            "Features and Usage guide",
            "Legal & Licenses",
            "Privacy & Security",
            "Report a Concern",
            "Third Party Notices & Consent"
        ])
        XCTAssertFalse(titles.contains(where: { $0.localizedCaseInsensitiveContains("About") }))
        XCTAssertFalse(titles.contains(where: { $0.localizedCaseInsensitiveContains("Search Operator") }))

        for topic in HelpTopic.allCases {
            XCTAssertFalse(topic.bodyText.localizedCaseInsensitiveContains("curatedtech"))
        }
    }
}
