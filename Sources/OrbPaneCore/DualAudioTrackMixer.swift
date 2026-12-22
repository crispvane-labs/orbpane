import Foundation
import AVFoundation
import CoreMedia

public enum DualAudioTrackMixerError: LocalizedError {
    case readerFailed(String)
    case writerFailed(String)
    case mixedTrackCount(Int)

    public var errorDescription: String? {
        switch self {
        case .readerFailed(let msg): return "Audio mix reader failed: \(msg)"
        case .writerFailed(let msg): return "Audio mix writer failed: \(msg)"
        case .mixedTrackCount(let count): return "Audio mix produced \(count) audio track(s); expected 1."
        }
    }
}

/// Collapses multi-track MP4 audio (system + microphone) into one 48 kHz stereo AAC track.
public enum DualAudioTrackMixer {
    public static func audioTrackCount(at url: URL) -> Int {
        AVURLAsset(url: url).tracks(withMediaType: .audio).count
    }

    /// If `url` has more than one audio track, rewrite it in place with a single mixed track.
    /// Returns the audio-track count after the optional rewrite.
    @discardableResult
    public static func mixToSingleAudioTrackIfNeeded(at url: URL) throws -> Int {
        let asset = AVURLAsset(url: url)
        let audioTracks = asset.tracks(withMediaType: .audio)
        let before = audioTracks.count
        guard before > 1 else { return before }

        // Stage entirely inside system temporaryDirectory so AVAssetWriter never creates
        // stray `.sb-...` or `orbpane-mix-...` files inside the user's output folder.
        let stagingDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("orbpane-mix-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        let tempURL = stagingDir.appendingPathComponent("mixed.mp4")
        defer { try? FileManager.default.removeItem(at: stagingDir) }

        try rewriteMixed(asset: asset, audioTracks: audioTracks, to: tempURL)
        let after = audioTrackCount(at: tempURL)
        guard after == 1 else {
            throw DualAudioTrackMixerError.mixedTrackCount(after)
        }

        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
        do {
            try FileManager.default.moveItem(at: tempURL, to: url)
        } catch {
            // Cross-volume fallback (e.g. /tmp -> external/cloud drive)
            try FileManager.default.copyItem(at: tempURL, to: url)
        }
        return audioTrackCount(at: url)
    }

    private static func rewriteMixed(
        asset: AVURLAsset,
        audioTracks: [AVAssetTrack],
        to outputURL: URL
    ) throws {
        if FileManager.default.fileExists(atPath: outputURL.path) {
            try FileManager.default.removeItem(at: outputURL)
        }

        let reader = try AVAssetReader(asset: asset)
        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true

        var videoOutput: AVAssetReaderTrackOutput?
        var videoInput: AVAssetWriterInput?
        if let videoTrack = asset.tracks(withMediaType: .video).first {
            let vOut = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: nil)
            vOut.alwaysCopiesSampleData = false
            guard reader.canAdd(vOut) else {
                throw DualAudioTrackMixerError.readerFailed("Cannot add video reader output")
            }
            reader.add(vOut)
            videoOutput = vOut

            let hint = videoTrack.formatDescriptions.first.map { $0 as! CMFormatDescription }
            let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: hint)
            vIn.expectsMediaDataInRealTime = false
            guard writer.canAdd(vIn) else {
                throw DualAudioTrackMixerError.writerFailed("Cannot add video writer input")
            }
            writer.add(vIn)
            videoInput = vIn
        }

        let pcmSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        let mixOutput = AVAssetReaderAudioMixOutput(audioTracks: audioTracks, audioSettings: pcmSettings)
        mixOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(mixOutput) else {
            throw DualAudioTrackMixerError.readerFailed("Cannot add audio mix output")
        }
        reader.add(mixOutput)

        let audioInput = AVAssetWriterInput(
            mediaType: .audio,
            outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: 192_000
            ]
        )
        audioInput.expectsMediaDataInRealTime = false
        guard writer.canAdd(audioInput) else {
            throw DualAudioTrackMixerError.writerFailed("Cannot add mixed audio writer input")
        }
        writer.add(audioInput)

        guard reader.startReading() else {
            throw DualAudioTrackMixerError.readerFailed(reader.error?.localizedDescription ?? "startReading failed")
        }
        guard writer.startWriting() else {
            throw DualAudioTrackMixerError.writerFailed(writer.error?.localizedDescription ?? "startWriting failed")
        }
        writer.startSession(atSourceTime: .zero)

        let group = DispatchGroup()
        if let videoInput, let videoOutput {
            group.enter()
            let videoQueue = DispatchQueue(label: "com.crispvanelabs.orbpane.mix.video")
            videoInput.requestMediaDataWhenReady(on: videoQueue) {
                while videoInput.isReadyForMoreMediaData {
                    if let sample = videoOutput.copyNextSampleBuffer() {
                        if !videoInput.append(sample) {
                            videoInput.markAsFinished()
                            group.leave()
                            return
                        }
                    } else {
                        videoInput.markAsFinished()
                        group.leave()
                        return
                    }
                }
            }
        }

        group.enter()
        let audioQueue = DispatchQueue(label: "com.crispvanelabs.orbpane.mix.audio")
        audioInput.requestMediaDataWhenReady(on: audioQueue) {
            while audioInput.isReadyForMoreMediaData {
                if let sample = mixOutput.copyNextSampleBuffer() {
                    if !audioInput.append(sample) {
                        audioInput.markAsFinished()
                        group.leave()
                        return
                    }
                } else {
                    audioInput.markAsFinished()
                    group.leave()
                    return
                }
            }
        }

        group.wait()

        if reader.status == .failed {
            writer.cancelWriting()
            throw DualAudioTrackMixerError.readerFailed(reader.error?.localizedDescription ?? "reader failed")
        }

        let finishSem = DispatchSemaphore(value: 0)
        writer.finishWriting { finishSem.signal() }
        finishSem.wait()
        guard writer.status == .completed else {
            throw DualAudioTrackMixerError.writerFailed(writer.error?.localizedDescription ?? "finishWriting failed")
        }
    }
}
