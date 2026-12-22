import Foundation

/// Timing rules for `MP4RecordingWriter`, in seconds so that they can be unit-tested without AVFoundation.
///
/// ScreenCaptureKit delivers a frame only when the captured content changes. The webcam bubble, virtual
/// pointer, click rings and keystroke HUD are composited by OrbPane, so they must keep moving while the
/// captured content is still: the writer re-renders the last frame whenever `repeatPTS` returns a time.
public struct VideoFramePacer: Equatable, Sendable {
    public let frameInterval: Double
    public private(set) var lastRealPTS: Double?
    public private(set) var lastRealArrival: Double?
    public private(set) var lastAppendedPTS: Double?

    public init(frameRate: Int) {
        self.frameInterval = 1.0 / Double(max(1, frameRate))
    }

    public mutating func noteRealFrame(pts: Double, arrival: Double) {
        lastRealPTS = pts
        lastRealArrival = arrival
    }

    public mutating func noteAppended(pts: Double) {
        lastAppendedPTS = pts
    }

    /// AVAssetWriter fails permanently on a non-increasing video timestamp, so check this before every append.
    public func canAppend(pts: Double) -> Bool {
        guard let last = lastAppendedPTS else { return true }
        return pts - last > 0.0005
    }

    /// Current position on the capture timeline, extrapolated from the last delivered frame. It carries
    /// that frame's delivery latency and makes no assumption about which clock stamps the frames.
    public func timelineNow(arrivalClock now: Double) -> Double? {
        guard let pts = lastRealPTS, let arrival = lastRealArrival else { return nil }
        return pts + max(0, now - arrival)
    }

    /// Timestamp for a repeated frame, or nil while real frames are arriving on schedule.
    public func repeatPTS(arrivalClock now: Double) -> Double? {
        guard let arrival = lastRealArrival,
              now - arrival >= frameInterval * 1.5,
              let candidate = timelineNow(arrivalClock: now) else { return nil }
        if let last = lastAppendedPTS, candidate - last < frameInterval * 0.9 { return nil }
        return candidate
    }
}

public enum AudioClockAlignment {
    /// Offset to subtract from an audio track's timestamps, decided at its first buffer.
    ///
    /// Zero when the buffer is close to the capture timeline: the track shares the video clock, and a
    /// device that simply started late keeps its true (late) position. Non-zero only when the track is
    /// stamped by an unrelated clock; it is then placed at the moment it arrived.
    public static func offset(
        firstAudioPTS: Double,
        timelineNow: Double,
        tolerance: Double = 1.0
    ) -> Double {
        let delta = firstAudioPTS - timelineNow
        return abs(delta) <= tolerance ? 0 : delta
    }
}
