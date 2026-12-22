import XCTest
import AVFoundation
import CoreGraphics
@testable import OrbPaneCore

final class Feature2CaptureTests: XCTestCase {

    func testYouTubeExportConfigurationDefaultsAndBitrates() {
        let hd30 = YouTubeExportConfiguration(resolution: .hd1080p, codec: .h264, frameRate: 30)
        XCTAssertTrue(hd30.optimizeForNetworkUse)
        XCTAssertEqual(hd30.audioSampleRate, 48_000)
        XCTAssertEqual(hd30.audioChannels, 2)
        XCTAssertEqual(hd30.effectiveVideoBitrate, 12_000_000)

        let uhd60 = YouTubeExportConfiguration(resolution: .uhd4K, codec: .hevc, frameRate: 60)
        XCTAssertEqual(uhd60.frameRate, 60)
        XCTAssertEqual(uhd60.effectiveVideoBitrate, 58_000_000)

        let settings = hd30.makeVideoOutputSettings()
        XCTAssertEqual(settings[AVVideoWidthKey] as? Int, 1920)
        XCTAssertEqual(settings[AVVideoHeightKey] as? Int, 1080)
        XCTAssertEqual(settings[AVVideoCodecKey] as? AVVideoCodecType, .h264)

        let audio = hd30.makeAudioOutputSettings()
        XCTAssertEqual(audio[AVSampleRateKey] as? Double, 48_000)
        XCTAssertEqual(audio[AVNumberOfChannelsKey] as? Int, 2)
    }

    func testDefaultFilenameIncludesResolutionTag() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertTrue(YouTubeExportConfiguration.defaultFilename(for: date, resolution: .uhd4K).hasSuffix("_4K.mp4"))
        XCTAssertTrue(YouTubeExportConfiguration.defaultFilename(for: date, resolution: .hd1080p).hasSuffix("_1080p.mp4"))
        XCTAssertTrue(YouTubeExportConfiguration.defaultFilename(for: date, resolution: .hd720p).hasSuffix("_720p.mp4"))
    }

    func testSanitizedSourceRectClampingAndEvenPixels() {
        let display = CGSize(width: 1920, height: 1080)

        // Tiny & negative rect -> clamped to >= 64x64 and >= 0,0
        let tiny = CaptureRegionMath.sanitizedSourceRect(CGRect(x: -50, y: -10, width: 15, height: 23), within: display)
        XCTAssertEqual(tiny.origin.x, 0)
        XCTAssertEqual(tiny.origin.y, 0)
        XCTAssertGreaterThanOrEqual(tiny.width, 64)
        XCTAssertGreaterThanOrEqual(tiny.height, 64)
        XCTAssertEqual(Int(tiny.width) % 2, 0)
        XCTAssertEqual(Int(tiny.height) % 2, 0)

        // Odd pixel coordinates -> rounded to even
        let odd = CaptureRegionMath.sanitizedSourceRect(CGRect(x: 101, y: 203, width: 501, height: 305), within: display)
        XCTAssertEqual(Int(odd.origin.x) % 2, 0)
        XCTAssertEqual(Int(odd.origin.y) % 2, 0)
        XCTAssertEqual(Int(odd.width) % 2, 0)
        XCTAssertEqual(Int(odd.height) % 2, 0)
    }

    func testAppKitToDisplayLocalRectConversion() {
        let displayFrame = CGRect(x: 0, y: 0, width: 1440, height: 900)
        // Top-left 400x300 box in AppKit bottom-left coordinates is at y = 600
        let appKitTopLeftBox = CGRect(x: 100, y: 600, width: 400, height: 300)
        let local = CaptureRegionMath.appKitToDisplayLocalRect(appKitTopLeftBox, displayFrame: displayFrame)
        XCTAssertEqual(local.origin.x, 100)
        XCTAssertEqual(local.origin.y, 0)
        XCTAssertEqual(local.width, 400)
        XCTAssertEqual(local.height, 300)
    }

    func testAspectFitIntoYouTube1080p() {
        // 4:3 source fitted into 16:9 1920x1080 -> 1440x1080 centered with 240px pillarbox
        let fitted = CaptureRegionMath.aspectFitRect(
            sourceSize: CGSize(width: 1200, height: 900),
            into: CGSize(width: 1920, height: 1080)
        )
        XCTAssertEqual(fitted.width, 1440)
        XCTAssertEqual(fitted.height, 1080)
        XCTAssertEqual(fitted.origin.x, 240)
        XCTAssertEqual(fitted.origin.y, 0)
    }

    func testNormalizedRegionRoundTrip() {
        let display = CGSize(width: 2560, height: 1440)
        let original = NormalizedRegionRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        let source = CaptureRegionMath.sourceRect(from: original, displaySize: display)
        XCTAssertEqual(source.origin.x, 640)
        XCTAssertEqual(source.origin.y, 360)
        XCTAssertEqual(source.width, 1280)
        XCTAssertEqual(source.height, 720)

        let back = CaptureRegionMath.normalizedRect(from: source, displaySize: display)
        XCTAssertEqual(back.x, 0.25, accuracy: 0.01)
        XCTAssertEqual(back.y, 0.25, accuracy: 0.01)
        XCTAssertEqual(back.width, 0.5, accuracy: 0.01)
        XCTAssertEqual(back.height, 0.5, accuracy: 0.01)
    }

    func testMultiDisplayRegionMathUnionAndTwoDisplaySlices() {
        let left = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let right = CGRect(x: 1512, y: 0, width: 2560, height: 1440)
        let union = MultiDisplayRegionMath.unionFrame(of: [left, right])
        XCTAssertEqual(union, CGRect(x: 0, y: 0, width: 4072, height: 1440))

        // Region spanning 512 pt on left display + 1000 pt on right display = 1512 pt wide
        let spanning = CGRect(x: 1000, y: 100, width: 1512, height: 600)
        let slices = MultiDisplayRegionMath.intersectingSlices(globalRegion: spanning, displayFrames: [left, right])
        XCTAssertEqual(slices.count, 2)
        XCTAssertEqual(slices[0].displayIndex, 0)
        XCTAssertEqual(slices[0].intersectionGlobalRect.width, 512, accuracy: 0.5)
        XCTAssertEqual(slices[0].canvasNormalizedRect.origin.x, 0.0, accuracy: 0.001)
        XCTAssertEqual(slices[1].displayIndex, 1)
        XCTAssertEqual(slices[1].intersectionGlobalRect.width, 1000, accuracy: 0.5)
        XCTAssertEqual(slices[1].canvasNormalizedRect.origin.x, 512.0 / 1512.0, accuracy: 0.001)
    }
}
