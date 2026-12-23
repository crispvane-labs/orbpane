import Foundation
import AVFoundation
import CoreMedia
import CoreVideo
import OrbPaneCore

public enum RecordingWriterError: LocalizedError {
    case failedToCreateWriter(String)
    case failedToStartWriting(String)
    case noFramesRecorded
    case finishFailed(String)

    public var errorDescription: String? {
        switch self {
        case .failedToCreateWriter(let msg): return "Could not initialize MP4 writer: \(msg)"
        case .failedToStartWriting(let msg): return "Could not start writing MP4: \(msg)"
        case .noFramesRecorded: return "No video frames were captured. Check Screen Recording permission in System Settings."
        case .finishFailed(let msg): return "Failed to finalize MP4 file: \(msg)"
        }
    }
}

private struct UncheckedSampleBuffer: @unchecked Sendable {
    let value: CMSampleBuffer
}

private struct UncheckedPixelBuffer: @unchecked Sendable {
    let value: CVPixelBuffer
}

public final class MP4RecordingWriter: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.crispvanelabs.orbpane.mp4writer", qos: .userInitiated, autoreleaseFrequency: .workItem)
    private let finalOutputURL: URL
    private let stagingDirURL: URL
    private let stagingOutputURL: URL
    private let writer: AVAssetWriter
    private let videoInput: AVAssetWriterInput
    private let pixelBufferAdaptor: AVAssetWriterInputPixelBufferAdaptor
    private let compositor: FrameCompositor
    private let systemAudioInput: AVAssetWriterInput?
    private let micAudioInput: AVAssetWriterInput?

    private var sessionStarted = false
    private var sessionStartPTS: CMTime = .invalid
    private var micClockOffset: CMTime?
    private var sysClockOffset: CMTime?
    private var videoFrameCount = 0
    private var isFinished = false
    private var isPaused = false
    private var pauseStartedHostTime: CMTime = .invalid
    private var accumulatedPauseDuration: CMTime = .zero

    private let overlayStateProvider: @Sendable () -> CompositorFrameState
    private let onFailure: @Sendable (String) -> Void
    private var didReportFailure = false
    private var pacer: VideoFramePacer
    private var lastRealPTS: CMTime = .invalid
    private var lastSourcePixelBuffer: CVPixelBuffer?
    private var stillContentTimer: (any DispatchSourceTimer)?

    public init(
        outputURL: URL,
        configuration: YouTubeExportConfiguration,
        includeSystemAudio: Bool,
        includeMicrophone: Bool,
        overlayStateProvider: @escaping @Sendable () -> CompositorFrameState,
        onFailure: @escaping @Sendable (String) -> Void
    ) throws {
        self.finalOutputURL = outputURL
        self.overlayStateProvider = overlayStateProvider
        self.onFailure = onFailure
        self.pacer = VideoFramePacer(frameRate: configuration.frameRate)

        // Write active AVAssetWriter output strictly inside a private temporary directory so
        // macOS AVAssetWriter fast-start `.sb-...` staging files never pollute the user's output folder.
        let stagingDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("orbpane-rec-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        } catch {
            throw RecordingWriterError.failedToCreateWriter("Could not create temporary staging directory: \(error.localizedDescription)")
        }
        self.stagingDirURL = stagingDir
        let stagingURL = stagingDir.appendingPathComponent("recording.mp4")
        self.stagingOutputURL = stagingURL

        do {
            self.writer = try AVAssetWriter(outputURL: stagingURL, fileType: .mp4)
        } catch {
            try? FileManager.default.removeItem(at: stagingDir)
            throw RecordingWriterError.failedToCreateWriter(error.localizedDescription)
        }

        self.writer.shouldOptimizeForNetworkUse = configuration.optimizeForNetworkUse

        let vInput = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: configuration.makeVideoOutputSettings()
        )
        vInput.expectsMediaDataInRealTime = true
        guard writer.canAdd(vInput) else {
            throw RecordingWriterError.failedToCreateWriter("Video settings not supported by AVAssetWriter.")
        }
        writer.add(vInput)
        self.videoInput = vInput

        let poolAttributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: configuration.resolution.width,
            kCVPixelBufferHeightKey as String: configuration.resolution.height,
            kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]
        ]
        self.pixelBufferAdaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: vInput,
            sourcePixelBufferAttributes: poolAttributes
        )
        self.compositor = FrameCompositor(
            targetSize: CGSize(
                width: configuration.resolution.width,
                height: configuration.resolution.height
            )
        )

        // Microphone first: YouTube and most players use only the first audio track of an MP4, and the
        // narration must not be the one that is dropped. (QuickTime plays both tracks.)
        if includeMicrophone {
            let mAudio = AVAssetWriterInput(
                mediaType: .audio,
                outputSettings: configuration.makeAudioOutputSettings()
            )
            mAudio.expectsMediaDataInRealTime = true
            if writer.canAdd(mAudio) {
                writer.add(mAudio)
                self.micAudioInput = mAudio
            } else {
                self.micAudioInput = nil
            }
        } else {
            self.micAudioInput = nil
        }

        if includeSystemAudio {
            let sAudio = AVAssetWriterInput(
                mediaType: .audio,
                outputSettings: configuration.makeAudioOutputSettings()
            )
            sAudio.expectsMediaDataInRealTime = true
            if writer.canAdd(sAudio) {
                writer.add(sAudio)
                self.systemAudioInput = sAudio
            } else {
                self.systemAudioInput = nil
            }
        } else {
            self.systemAudioInput = nil
        }

        guard writer.startWriting() else {
            throw RecordingWriterError.failedToStartWriting(writer.error?.localizedDescription ?? "Unknown error")
        }
    }

    /// Pauses or resumes writing video, system audio, and microphone samples while subtracting
    /// the paused duration from subsequent timestamps so the final MP4 plays seamlessly without gaps.
    public func setPaused(_ paused: Bool) {
        let now = CMClockGetTime(CMClockGetHostTimeClock())
        queue.async { [weak self] in
            guard let self, !self.isFinished else { return }
            if paused && !self.isPaused {
                self.isPaused = true
                self.pauseStartedHostTime = now
            } else if !paused && self.isPaused {
                if self.pauseStartedHostTime.isValid {
                    let delta = CMTimeSubtract(now, self.pauseStartedHostTime)
                    if delta.isNumeric && CMTimeCompare(delta, .zero) > 0 {
                        self.accumulatedPauseDuration = CMTimeAdd(self.accumulatedPauseDuration, delta)
                    }
                }
                self.pauseStartedHostTime = .invalid
                self.isPaused = false
            }
        }
    }

    public func appendVideo(_ sampleBuffer: CMSampleBuffer, state: CompositorFrameState) {
        guard CMSampleBufferIsValid(sampleBuffer),
              CMSampleBufferDataIsReady(sampleBuffer),
              CMSampleBufferGetImageBuffer(sampleBuffer) != nil else {
            return
        }

        let box = UncheckedSampleBuffer(value: sampleBuffer)
        let arrival = Self.hostSeconds()
        queue.async { [weak self] in
            guard let self, self.canWrite(), !self.isPaused else { return }
            guard let sourcePixelBuffer = CMSampleBufferGetImageBuffer(box.value) else { return }
            let rawPTS = CMSampleBufferGetPresentationTimeStamp(box.value)
            guard rawPTS.isNumeric else { return }
            let pts = CMTimeSubtract(rawPTS, self.accumulatedPauseDuration)

            if !self.sessionStarted {
                self.sessionStartPTS = pts
                self.writer.startSession(atSourceTime: pts)
                self.sessionStarted = true
                self.startStillContentTimer()
            }

            // Remember the newest content even if this frame is not written, so that a repeat shows it.
            self.lastRealPTS = pts
            self.lastSourcePixelBuffer = sourcePixelBuffer
            self.pacer.noteRealFrame(pts: CMTimeGetSeconds(pts), arrival: arrival)

            guard self.pacer.canAppend(pts: CMTimeGetSeconds(pts)),
                  self.videoInput.isReadyForMoreMediaData else { return }

            if self.pixelBufferAdaptor.pixelBufferPool != nil {
                self.appendComposited(sourcePixelBuffer, at: pts, state: state)
            } else if self.videoInput.append(box.value) {
                self.videoFrameCount += 1
                self.pacer.noteAppended(pts: CMTimeGetSeconds(pts))
            } else {
                self.reportFailureIfNeeded()
            }
        }
    }

    private static func hostSeconds() -> Double {
        CMTimeGetSeconds(CMClockGetTime(CMClockGetHostTimeClock()))
    }

    /// Runs on `queue`. Also surfaces a writer that has failed (for example, disk full), which would
    /// otherwise discard every later frame while the UI still shows a running recording.
    private func canWrite() -> Bool {
        guard !isFinished else { return false }
        if writer.status == .writing { return true }
        reportFailureIfNeeded()
        return false
    }

    private func reportFailureIfNeeded() {
        guard writer.status == .failed, !didReportFailure else { return }
        didReportFailure = true
        onFailure(writer.error?.localizedDescription ?? "The video file could not be written.")
    }

    private func appendComposited(_ source: CVPixelBuffer, at pts: CMTime, state: CompositorFrameState) {
        guard let pool = pixelBufferAdaptor.pixelBufferPool,
              let composited = compositor.render(sourcePixelBuffer: source, into: pool, state: state) else { return }
        if pixelBufferAdaptor.append(composited, withPresentationTime: pts) {
            videoFrameCount += 1
            pacer.noteAppended(pts: CMTimeGetSeconds(pts))
        } else {
            reportFailureIfNeeded()
        }
    }

    /// ScreenCaptureKit sends no frames while the captured content is still. Without this timer the
    /// webcam bubble, pointer and keystroke HUD freeze in the video until something on screen changes.
    private func startStillContentTimer() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + pacer.frameInterval, repeating: pacer.frameInterval, leeway: .milliseconds(2))
        timer.setEventHandler { [weak self] in
            self?.repeatLastFrameIfContentIsStill()
        }
        stillContentTimer = timer
        timer.resume()
    }

    private func repeatLastFrameIfContentIsStill() {
        guard canWrite(),
              !isPaused,
              videoInput.isReadyForMoreMediaData,
              let source = lastSourcePixelBuffer,
              let realSeconds = pacer.lastRealPTS,
              let seconds = pacer.repeatPTS(arrivalClock: Self.hostSeconds()),
              pacer.canAppend(pts: seconds) else { return }
        let elapsed = CMTime(seconds: seconds - realSeconds, preferredTimescale: 1_000_000_000)
        appendComposited(source, at: CMTimeAdd(lastRealPTS, elapsed), state: overlayStateProvider())
    }

    private func stopStillContentTimer() {
        stillContentTimer?.cancel()
        stillContentTimer = nil
        lastSourcePixelBuffer = nil
    }

    /// Appends a pre-stitched multi-display CVPixelBuffer directly into the MP4 writer.
    public func appendVideoPixelBuffer(_ pixelBuffer: CVPixelBuffer, at rawPTS: CMTime, state: CompositorFrameState) {
        guard rawPTS.isNumeric else { return }
        let box = UncheckedPixelBuffer(value: pixelBuffer)
        let arrival = Self.hostSeconds()
        queue.async { [weak self] in
            guard let self, self.canWrite(), !self.isPaused else { return }
            let pts = CMTimeSubtract(rawPTS, self.accumulatedPauseDuration)

            if !self.sessionStarted {
                self.sessionStartPTS = pts
                self.writer.startSession(atSourceTime: pts)
                self.sessionStarted = true
                self.startStillContentTimer()
            }

            self.lastRealPTS = pts
            self.lastSourcePixelBuffer = box.value
            self.pacer.noteRealFrame(pts: CMTimeGetSeconds(pts), arrival: arrival)

            guard self.pacer.canAppend(pts: CMTimeGetSeconds(pts)),
                  self.videoInput.isReadyForMoreMediaData else { return }

            if self.pixelBufferAdaptor.pixelBufferPool != nil {
                self.appendComposited(box.value, at: pts, state: state)
            }
        }
    }

    /// Seeds the first video frame immediately when a pre-warmed stream opens its recording gate
    /// (ensuring static screens begin writing at t = 0.000s aligned with live warmed microphone audio).
    public func seedWarmFrameIfNeeded(_ sampleBuffer: CMSampleBuffer, state: CompositorFrameState) {
        guard CMSampleBufferIsValid(sampleBuffer),
              CMSampleBufferDataIsReady(sampleBuffer),
              CMSampleBufferGetImageBuffer(sampleBuffer) != nil else {
            return
        }
        let box = UncheckedSampleBuffer(value: sampleBuffer)
        let nowPTS = CMClockGetTime(CMClockGetHostTimeClock())
        let arrival = Self.hostSeconds()
        queue.async { [weak self] in
            guard let self, self.canWrite(), !self.sessionStarted else { return }
            guard let sourcePixelBuffer = CMSampleBufferGetImageBuffer(box.value) else { return }
            guard nowPTS.isNumeric else { return }

            self.sessionStartPTS = nowPTS
            self.writer.startSession(atSourceTime: nowPTS)
            self.sessionStarted = true
            self.startStillContentTimer()

            self.lastRealPTS = nowPTS
            self.lastSourcePixelBuffer = sourcePixelBuffer
            self.pacer.noteRealFrame(pts: CMTimeGetSeconds(nowPTS), arrival: arrival)

            if self.videoInput.isReadyForMoreMediaData, self.pixelBufferAdaptor.pixelBufferPool != nil {
                self.appendComposited(sourcePixelBuffer, at: nowPTS, state: state)
            }
        }
    }

    /// Returns the current size in bytes of the actively recording staged MP4 file.
    public func currentStagedFileSizeBytes() -> Int64 {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: stagingOutputURL.path),
              let size = attrs[.size] as? NSNumber else {
            return 0
        }
        return size.int64Value
    }

    /// Abandons a recording that never started and removes its partial file.
    public func cancel() {
        queue.async {
            guard !self.isFinished else { return }
            self.isFinished = true
            self.stopStillContentTimer()
            self.writer.cancelWriting()
            try? FileManager.default.removeItem(at: self.stagingDirURL)
        }
    }

    public func appendSystemAudio(_ sampleBuffer: CMSampleBuffer) {
        guard CMSampleBufferIsValid(sampleBuffer), CMSampleBufferDataIsReady(sampleBuffer) else { return }
        let box = UncheckedSampleBuffer(value: sampleBuffer)
        queue.async { [weak self] in
            guard let self,
                  !self.isFinished,
                  !self.isPaused,
                  self.sessionStarted,
                  self.writer.status == .writing,
                  let input = self.systemAudioInput,
                  input.isReadyForMoreMediaData else { return }
            let aligned = self.alignAudioSampleBuffer(box.value, clockOffset: &self.sysClockOffset)
            input.append(aligned)
        }
    }

    public func appendMicrophoneAudio(_ sampleBuffer: CMSampleBuffer) {
        guard CMSampleBufferIsValid(sampleBuffer), CMSampleBufferDataIsReady(sampleBuffer) else { return }
        let box = UncheckedSampleBuffer(value: sampleBuffer)
        queue.async { [weak self] in
            guard let self,
                  !self.isFinished,
                  !self.isPaused,
                  self.sessionStarted,
                  self.writer.status == .writing,
                  let input = self.micAudioInput,
                  input.isReadyForMoreMediaData else { return }
            let aligned = self.alignAudioSampleBuffer(box.value, clockOffset: &self.micClockOffset)
            input.append(aligned)
        }
    }

    /// Rebases an audio track only when it is stamped by a clock unrelated to the video's. A device that
    /// merely started late keeps its timestamps: moving it to `sessionStartPTS` would put the whole
    /// narration ahead of the picture by the start-up delay.
    private func alignAudioSampleBuffer(_ sample: CMSampleBuffer, clockOffset: inout CMTime?) -> CMSampleBuffer {
        guard sessionStartPTS.isValid else { return sample }
        let pts = CMSampleBufferGetPresentationTimeStamp(sample)
        guard pts.isValid else { return sample }

        if clockOffset == nil {
            let seconds = AudioClockAlignment.offset(
                firstAudioPTS: CMTimeGetSeconds(pts),
                timelineNow: pacer.timelineNow(arrivalClock: Self.hostSeconds()) ?? CMTimeGetSeconds(sessionStartPTS)
            )
            clockOffset = seconds == 0 ? .zero : CMTime(seconds: seconds, preferredTimescale: 1_000_000_000)
        }

        let totalOffset = CMTimeAdd(clockOffset ?? .zero, accumulatedPauseDuration)
        guard CMTimeCompare(totalOffset, .zero) != 0 else {
            return sample
        }
        var count: CMItemCount = 0
        CMSampleBufferGetSampleTimingInfoArray(sample, entryCount: 0, arrayToFill: nil, entriesNeededOut: &count)
        guard count > 0 else { return sample }
        var timing = Array(repeating: CMSampleTimingInfo(), count: count)
        guard CMSampleBufferGetSampleTimingInfoArray(sample, entryCount: count, arrayToFill: &timing, entriesNeededOut: &count) == noErr else {
            return sample
        }
        for i in 0..<timing.count {
            if timing[i].presentationTimeStamp.isValid {
                let shifted = CMTimeSubtract(timing[i].presentationTimeStamp, totalOffset)
                timing[i].presentationTimeStamp = CMTimeMaximum(shifted, sessionStartPTS)
            }
            if timing[i].decodeTimeStamp.isValid {
                let shifted = CMTimeSubtract(timing[i].decodeTimeStamp, totalOffset)
                timing[i].decodeTimeStamp = CMTimeMaximum(shifted, sessionStartPTS)
            }
        }
        var adjusted: CMSampleBuffer?
        let status = CMSampleBufferCreateCopyWithNewTiming(
            allocator: kCFAllocatorDefault,
            sampleBuffer: sample,
            sampleTimingEntryCount: timing.count,
            sampleTimingArray: &timing,
            sampleBufferOut: &adjusted
        )
        return (status == noErr && adjusted != nil) ? adjusted! : sample
    }

    public func finish() async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [weak self] in
                guard let self else {
                    continuation.resume(throwing: RecordingWriterError.finishFailed("Writer deallocated"))
                    return
                }
                guard !self.isFinished else {
                    continuation.resume(returning: self.finalOutputURL)
                    return
                }
                self.isFinished = true
                self.stopStillContentTimer()

                if !self.sessionStarted || self.videoFrameCount == 0 {
                    self.writer.cancelWriting()
                    try? FileManager.default.removeItem(at: self.stagingDirURL)
                    continuation.resume(throwing: RecordingWriterError.noFramesRecorded)
                    return
                }

                guard self.writer.status == .writing else {
                    let msg = self.writer.error?.localizedDescription ?? "Writer status \(self.writer.status.rawValue)"
                    try? FileManager.default.removeItem(at: self.stagingDirURL)
                    continuation.resume(throwing: RecordingWriterError.finishFailed(msg))
                    return
                }

                self.videoInput.markAsFinished()
                self.systemAudioInput?.markAsFinished()
                self.micAudioInput?.markAsFinished()

                self.writer.finishWriting {
                    if self.writer.status == .completed {
                        let stagedURL = self.stagingOutputURL
                        let stagingDir = self.stagingDirURL
                        let finalURL = self.finalOutputURL
                        DispatchQueue.global(qos: .userInitiated).async {
                            defer { try? FileManager.default.removeItem(at: stagingDir) }
                            // Mix dual audio tracks strictly inside temporary staging space so no `.sb-...`
                            // or `orbpane-mix-...` temp files ever appear in the user's output folder.
                            _ = try? DualAudioTrackMixer.mixToSingleAudioTrackIfNeeded(at: stagedURL)
                            do {
                                if FileManager.default.fileExists(atPath: finalURL.path) {
                                    try FileManager.default.removeItem(at: finalURL)
                                }
                                do {
                                    try FileManager.default.moveItem(at: stagedURL, to: finalURL)
                                } catch {
                                    // Cross-volume fallback (e.g. /tmp -> Google Drive / external disk)
                                    try FileManager.default.copyItem(at: stagedURL, to: finalURL)
                                }
                                continuation.resume(returning: finalURL)
                            } catch {
                                continuation.resume(throwing: RecordingWriterError.finishFailed(error.localizedDescription))
                            }
                        }
                    } else {
                        let msg = self.writer.error?.localizedDescription ?? "Writer status \(self.writer.status.rawValue)"
                        try? FileManager.default.removeItem(at: self.stagingDirURL)
                        continuation.resume(throwing: RecordingWriterError.finishFailed(msg))
                    }
                }
            }
        }
    }
}
