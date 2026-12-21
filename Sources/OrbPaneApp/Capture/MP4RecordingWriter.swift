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

public final class MP4RecordingWriter: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.crispvanelabs.orbpane.mp4writer", qos: .userInitiated)
    private let outputURL: URL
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

    public init(
        outputURL: URL,
        configuration: YouTubeExportConfiguration,
        includeSystemAudio: Bool,
        includeMicrophone: Bool
    ) throws {
        self.outputURL = outputURL
        if FileManager.default.fileExists(atPath: outputURL.path) {
            try? FileManager.default.removeItem(at: outputURL)
        }

        do {
            self.writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
        } catch {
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

        guard writer.startWriting() else {
            throw RecordingWriterError.failedToStartWriting(writer.error?.localizedDescription ?? "Unknown error")
        }
    }

    public func appendVideo(_ sampleBuffer: CMSampleBuffer, state: CompositorFrameState) {
        guard CMSampleBufferIsValid(sampleBuffer),
              CMSampleBufferDataIsReady(sampleBuffer),
              CMSampleBufferGetImageBuffer(sampleBuffer) != nil else {
            return
        }

        let box = UncheckedSampleBuffer(value: sampleBuffer)
        queue.async { [weak self] in
            guard let self, !self.isFinished, self.writer.status == .writing else { return }
            guard let sourcePixelBuffer = CMSampleBufferGetImageBuffer(box.value) else { return }
            let pts = CMSampleBufferGetPresentationTimeStamp(box.value)

            if !self.sessionStarted {
                self.sessionStartPTS = pts
                self.writer.startSession(atSourceTime: pts)
                self.sessionStarted = true
            }

            guard self.videoInput.isReadyForMoreMediaData else { return }

            if let pool = self.pixelBufferAdaptor.pixelBufferPool,
               let composited = self.compositor.render(
                   sourcePixelBuffer: sourcePixelBuffer,
                   into: pool,
                   state: state
               ) {
                if self.pixelBufferAdaptor.append(composited, withPresentationTime: pts) {
                    self.videoFrameCount += 1
                }
            } else if self.videoInput.append(box.value) {
                self.videoFrameCount += 1
            }
        }
    }

    public func appendSystemAudio(_ sampleBuffer: CMSampleBuffer) {
        guard CMSampleBufferIsValid(sampleBuffer), CMSampleBufferDataIsReady(sampleBuffer) else { return }
        let box = UncheckedSampleBuffer(value: sampleBuffer)
        queue.async { [weak self] in
            guard let self,
                  !self.isFinished,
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
                  self.sessionStarted,
                  self.writer.status == .writing,
                  let input = self.micAudioInput,
                  input.isReadyForMoreMediaData else { return }
            let aligned = self.alignAudioSampleBuffer(box.value, clockOffset: &self.micClockOffset)
            input.append(aligned)
        }
    }

    /// Eliminates long initial microphone/audio silence by aligning the first audio buffer's hardware
    /// clock cleanly to `sessionStartPTS` when the audio clock diverges from the video clock.
    private func alignAudioSampleBuffer(_ sample: CMSampleBuffer, clockOffset: inout CMTime?) -> CMSampleBuffer {
        guard sessionStartPTS.isValid else { return sample }
        let pts = CMSampleBufferGetPresentationTimeStamp(sample)
        guard pts.isValid else { return sample }

        if clockOffset == nil {
            let delta = CMTimeSubtract(pts, sessionStartPTS)
            let deltaSec = CMTimeGetSeconds(delta)
            // If audio hardware clock is ahead/behind video start by > 0.35s, snap its offset to sessionStartPTS
            if abs(deltaSec) > 0.35 {
                clockOffset = delta
            } else {
                clockOffset = .zero
            }
        }

        guard let offset = clockOffset, CMTimeCompare(offset, .zero) != 0 else {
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
                let shifted = CMTimeSubtract(timing[i].presentationTimeStamp, offset)
                timing[i].presentationTimeStamp = CMTimeMaximum(shifted, sessionStartPTS)
            }
            if timing[i].decodeTimeStamp.isValid {
                let shifted = CMTimeSubtract(timing[i].decodeTimeStamp, offset)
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
                    continuation.resume(returning: self.outputURL)
                    return
                }
                self.isFinished = true

                if !self.sessionStarted || self.videoFrameCount == 0 {
                    self.writer.cancelWriting()
                    try? FileManager.default.removeItem(at: self.outputURL)
                    continuation.resume(throwing: RecordingWriterError.noFramesRecorded)
                    return
                }

                self.videoInput.markAsFinished()
                self.systemAudioInput?.markAsFinished()
                self.micAudioInput?.markAsFinished()

                self.writer.finishWriting {
                    if self.writer.status == .completed {
                        continuation.resume(returning: self.outputURL)
                    } else {
                        let msg = self.writer.error?.localizedDescription ?? "Writer status \(self.writer.status.rawValue)"
                        continuation.resume(throwing: RecordingWriterError.finishFailed(msg))
                    }
                }
            }
        }
    }
}
