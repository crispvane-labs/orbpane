import AppKit
import SwiftUI
import AVFoundation
import AVKit
import UniformTypeIdentifiers
import OrbPaneCore

@MainActor
public final class MediaBackdropController: ObservableObject {
    @Published public private(set) var mediaKind: CanvasMediaKind = .none
    @Published public private(set) var loadedImage: NSImage?
    @Published public private(set) var isPlaying: Bool = false
    @Published public var isLooping: Bool = true
    @Published public var isMuted: Bool = false {
        didSet { player?.isMuted = isMuted }
    }
    @Published public private(set) var currentSeconds: Double = 0
    @Published public private(set) var durationSeconds: Double = 0
    @Published public private(set) var insertedBackdropCount: Int = 0
    @Published public var limitNotice: String?
    @Published public private(set) var statusMessage: String = "Insert an image or video to display behind the PiP webcam bubble."

    public private(set) var player: AVPlayer?
    private var timeObserverToken: Any?
    private var endObserver: NSObjectProtocol?
    private var activeSecurityScopedURL: URL?

    public init() {}

    private func canInsertAnotherBackdrop() -> Bool {
        guard CanvasSecurityLimits.canInsert(currentCount: insertedBackdropCount) else {
            let msg = "Security limit reached: maximum \(CanvasSecurityLimits.maxObjectsPerFunction) media backdrops allowed."
            limitNotice = msg
            statusMessage = msg
            return false
        }
        return true
    }

    public func insertAnyBackdropMediaFromPanel() {
        guard canInsertAnotherBackdrop() else { return }
        let panel = NSOpenPanel()
        panel.title = "Choose Media Backdrop (Image or Video)"
        panel.allowedContentTypes = [.image, .movie, .video, .audiovisualContent]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.resolvesAliases = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        loadMedia(url: url)
    }

    public func insertImageFromPanel() {
        guard canInsertAnotherBackdrop() else { return }
        let panel = NSOpenPanel()
        panel.title = "Insert Canvas Backdrop Image"
        panel.allowedContentTypes = [.image]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.resolvesAliases = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        loadMedia(url: url)
    }

    public func insertVideoFromPanel() {
        guard canInsertAnotherBackdrop() else { return }
        let panel = NSOpenPanel()
        panel.title = "Insert Canvas Backdrop Video"
        panel.allowedContentTypes = [.movie, .video, .audiovisualContent]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.resolvesAliases = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        loadMedia(url: url, forceVideo: true)
    }

    public func loadMedia(url: URL, forceVideo: Bool = false) {
        guard canInsertAnotherBackdrop() else { return }
        clearMedia(resetCount: false)
        if url.startAccessingSecurityScopedResource() {
            activeSecurityScopedURL = url
        }
        let classified = forceVideo ? CanvasMediaKind.video(url) : CanvasMediaValidator.classify(url: url)
        switch classified {
        case .image(let imgURL):
            guard let img = NSImage(contentsOf: imgURL) else {
                statusMessage = "Could not load image: \(imgURL.lastPathComponent)"
                return
            }
            self.loadedImage = img
            self.mediaKind = .image(imgURL)
            self.insertedBackdropCount += 1
            self.limitNotice = nil
            self.statusMessage = "Image loaded: \(imgURL.lastPathComponent)"

        case .video(let vidURL):
            let item = AVPlayerItem(url: vidURL)
            let avPlayer = AVPlayer(playerItem: item)
            avPlayer.isMuted = isMuted
            self.player = avPlayer
            self.mediaKind = .video(vidURL)
            self.insertedBackdropCount += 1
            self.limitNotice = nil
            self.isPlaying = false
            self.currentSeconds = 0
            self.durationSeconds = 0
            self.statusMessage = "Video ready: \(vidURL.lastPathComponent) — click Play Video and Start Recording"

            Task { @MainActor in
                if let dur = try? await item.asset.load(.duration) {
                    let secs = CMTimeGetSeconds(dur)
                    if secs.isFinite && secs > 0 {
                        self.durationSeconds = secs
                    }
                }
            }

            let interval = CMTime(seconds: 0.2, preferredTimescale: 600)
            timeObserverToken = avPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
                let secs = CMTimeGetSeconds(time)
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if secs.isFinite && secs >= 0 {
                        self.currentSeconds = secs
                    }
                }
            }

            endObserver = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime,
                object: item,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if self.isLooping {
                        self.player?.seek(to: .zero)
                        self.player?.play()
                        self.isPlaying = true
                    } else {
                        self.isPlaying = false
                    }
                }
            }

        case .none:
            statusMessage = "Unsupported media type: \(url.lastPathComponent)"
        }
    }

    public func togglePlayPause() {
        guard let player else { return }
        if isPlaying {
            player.pause()
            isPlaying = false
        } else {
            if durationSeconds > 0, currentSeconds >= durationSeconds - 0.1 {
                player.seek(to: .zero)
            }
            player.play()
            isPlaying = true
        }
    }

    public func restartVideo() {
        guard let player else { return }
        player.seek(to: .zero)
        currentSeconds = 0
        if isPlaying {
            player.play()
        }
    }

    public func seek(to seconds: Double) {
        guard let player else { return }
        let clamped = max(0, min(seconds, max(durationSeconds, 0)))
        player.seek(to: CMTime(seconds: clamped, preferredTimescale: 600))
        currentSeconds = clamped
    }

    public func clearMedia(resetCount: Bool = true) {
        if let token = timeObserverToken, let player {
            player.removeTimeObserver(token)
        }
        timeObserverToken = nil
        if let obs = endObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        endObserver = nil
        player?.pause()
        player = nil
        activeSecurityScopedURL?.stopAccessingSecurityScopedResource()
        activeSecurityScopedURL = nil
        loadedImage = nil
        mediaKind = .none
        isPlaying = false
        currentSeconds = 0
        durationSeconds = 0
        if resetCount {
            insertedBackdropCount = 0
            limitNotice = nil
        }
        statusMessage = "Insert an image or video to display behind the PiP webcam bubble."
    }
}

public struct CanvasAVPlayerRepresentable: NSViewRepresentable {
    public let player: AVPlayer

    public init(player: AVPlayer) {
        self.player = player
    }

    public func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .none
        view.videoGravity = .resizeAspect
        view.player = player
        return view
    }

    public func updateNSView(_ nsView: AVPlayerView, context: Context) {
        if nsView.player !== player {
            nsView.player = player
        }
    }
}
