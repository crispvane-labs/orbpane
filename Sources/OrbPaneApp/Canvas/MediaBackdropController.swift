import AppKit
import SwiftUI
import AVFoundation
import AVKit
import CoreImage
import UniformTypeIdentifiers
import OrbPaneCore

@MainActor
public final class MediaBackdropController: ObservableObject {
    @Published public private(set) var slideDeck: SlideDeckState = SlideDeckState()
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
    @Published public private(set) var statusMessage: String = "Insert an image, video, or YouTube link onto this slide."

    /// Cached high-res images and AVPlayers for per-slide embedded objects & slide thumbnails
    public var slideThumbnails: [UUID: NSImage] = [:]
    public var slideHighResImages: [UUID: NSImage] = [:]
    public var slideVideoPlayers: [UUID: AVPlayer] = [:]
    private var slideSecurityScopedURLs: [UUID: URL] = [:]

    public private(set) var player: AVPlayer?
    private var timeObserverToken: Any?
    private var endObserver: NSObjectProtocol?
    private var activeSecurityScopedURL: URL?

    public init() {}

    public var currentSlide: CanvasSlide {
        slideDeck.currentSlide
    }

    public var currentSlideEmbeddedObjects: [CanvasEmbeddedObject] {
        slideDeck.currentSlide.embeddedObjects
    }

    public var currentSlideHasAnyContent: Bool {
        mediaKind != .none
            || !currentSlideEmbeddedObjects.isEmpty
            || !slideDeck.currentSlide.text.isEmpty
    }

    public func updateCurrentSlideText(_ text: String) {
        if slideDeck.currentSlide.text != text {
            slideDeck.updateCurrentText(text)
        }
    }

    private var totalEmbeddedImageCount: Int {
        slideDeck.slides.flatMap(\.embeddedObjects).filter { if case .image = $0.kind { return true }; return false }.count
    }

    private var totalEmbeddedVideoCount: Int {
        slideDeck.slides.flatMap(\.embeddedObjects).filter { if case .video = $0.kind { return true }; return false }.count
    }

    private var totalEmbeddedYouTubeCount: Int {
        slideDeck.slides.flatMap(\.embeddedObjects).filter { if case .youtube = $0.kind { return true }; return false }.count
    }

    private var totalEmbeddedTextboxCount: Int {
        slideDeck.slides.flatMap(\.embeddedObjects).filter { if case .textbox = $0.kind { return true }; return false }.count
    }

    private var totalEmbeddedLineCount: Int {
        slideDeck.slides.flatMap(\.embeddedObjects).filter { if case .line = $0.kind { return true }; return false }.count
    }

    private var totalEmbeddedArrowCount: Int {
        slideDeck.slides.flatMap(\.embeddedObjects).filter { if case .arrow = $0.kind { return true }; return false }.count
    }

    private var totalEmbeddedShapeCount: Int {
        slideDeck.slides.flatMap(\.embeddedObjects).filter { if case .shape = $0.kind { return true }; return false }.count
    }

    private var totalEmbeddedDrawingCount: Int {
        slideDeck.slides.flatMap(\.embeddedObjects).filter { if case .drawing = $0.kind { return true }; return false }.count
    }

    // MARK: - Google Slides–Style Deck Management

    public func addSlide(maxLimit: Int = CanvasSecurityLimits.defaultMaxSlidesLimit) {
        pauseCurrentSlidePlayback()
        guard slideDeck.addSlide(maxLimit: maxLimit) else {
            limitNotice = "Security limit reached: maximum \(max(1, maxLimit)) slides allowed."
            return
        }
        limitNotice = nil
        syncDisplayToSelectedSlide()
    }

    public func deleteCurrentSlide() {
        pauseCurrentSlidePlayback()
        let removedSlide = slideDeck.currentSlide
        for obj in removedSlide.embeddedObjects {
            cleanupEmbeddedObjectResources(id: obj.id)
        }
        slideThumbnails.removeValue(forKey: removedSlide.id)
        slideDeck.deleteCurrentSlide()
        limitNotice = nil
        syncDisplayToSelectedSlide()
    }

    public func selectSlide(at index: Int) {
        guard index != slideDeck.selectedIndex, slideDeck.slides.indices.contains(index) else { return }
        pauseCurrentSlidePlayback()
        slideDeck.selectSlide(at: index)
        syncDisplayToSelectedSlide()
    }

    private func pauseCurrentSlidePlayback() {
        player?.pause()
        isPlaying = false
        for obj in currentSlideEmbeddedObjects {
            slideVideoPlayers[obj.id]?.pause()
        }
    }

    private func syncDisplayToSelectedSlide() {
        teardownBackdropPlayerOnly()
        let kind = slideDeck.currentSlide.backdropKind
        switch kind {
        case .none:
            mediaKind = .none
            loadedImage = nil
            statusMessage = "Slide \(slideDeck.selectedIndex + 1): Insert an image, video, or YouTube link."
        case .image(let url):
            if let cached = slideThumbnails[slideDeck.currentSlide.id] {
                loadedImage = cached
                mediaKind = .image(url)
                statusMessage = "Slide \(slideDeck.selectedIndex + 1): \(url.lastPathComponent)"
            } else {
                loadMediaInternal(url: url, forceVideo: false, incrementCount: false)
            }
        case .video(let url):
            loadMediaInternal(url: url, forceVideo: true, incrementCount: false)
        }
    }

    // MARK: - Slide Backdrop Insertion (Capped at 88)

    private func canInsertAnotherBackdrop() -> Bool {
        guard CanvasSecurityLimits.canInsert(currentCount: insertedBackdropCount) else {
            let msg = "Security limit reached: maximum \(CanvasSecurityLimits.maxObjectsPerFunction) slide backdrops allowed."
            limitNotice = msg
            statusMessage = msg
            return false
        }
        return true
    }

    public func insertAnyBackdropMediaFromPanel() {
        guard canInsertAnotherBackdrop() else { return }
        let panel = NSOpenPanel()
        panel.title = "Choose Slide Media (Image or Video)"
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
        panel.title = "Insert Slide Backdrop Image"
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
        panel.title = "Insert Slide Backdrop Video"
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
        loadMediaInternal(url: url, forceVideo: forceVideo, incrementCount: true)
    }

    private func loadMediaInternal(url: URL, forceVideo: Bool, incrementCount: Bool) {
        teardownBackdropPlayerOnly()
        if url.startAccessingSecurityScopedResource() {
            activeSecurityScopedURL = url
        }
        let classified = forceVideo ? CanvasMediaKind.video(url) : CanvasMediaValidator.classify(url: url)
        switch classified {
        case .image(let imgURL):
            guard let rawImg = NSImage(contentsOf: imgURL) else {
                statusMessage = "Could not load image: \(imgURL.lastPathComponent)"
                return
            }
            let upscaledImg = Self.upscaleHighQuality(rawImg, targetLongEdge: 3840)
            self.loadedImage = upscaledImg
            self.mediaKind = .image(imgURL)
            self.slideDeck.updateCurrentBackdrop(.image(imgURL))
            self.slideThumbnails[slideDeck.currentSlide.id] = upscaledImg
            if incrementCount { self.insertedBackdropCount += 1 }
            self.limitNotice = nil
            self.statusMessage = "Slide \(slideDeck.selectedIndex + 1): \(imgURL.lastPathComponent)"

        case .video(let vidURL):
            let item = AVPlayerItem(url: vidURL)
            let avPlayer = AVPlayer(playerItem: item)
            avPlayer.isMuted = isMuted
            self.player = avPlayer
            self.mediaKind = .video(vidURL)
            self.slideDeck.updateCurrentBackdrop(.video(vidURL))
            self.slideThumbnails.removeValue(forKey: slideDeck.currentSlide.id)
            if incrementCount { self.insertedBackdropCount += 1 }
            self.limitNotice = nil
            self.isPlaying = false
            self.currentSeconds = 0
            self.durationSeconds = 0
            self.statusMessage = "Slide \(slideDeck.selectedIndex + 1): \(vidURL.lastPathComponent) — click Play Video and Start Recording"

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

    // MARK: - Per-Slide Draggable/Resizable Embedded Objects (Capped at 88 per function)

    public func insertEmbeddedImageOnCurrentSlide() {
        guard CanvasSecurityLimits.canInsert(currentCount: totalEmbeddedImageCount) else {
            limitNotice = "Security limit reached: maximum \(CanvasSecurityLimits.maxObjectsPerFunction) embedded images allowed."
            return
        }
        let panel = NSOpenPanel()
        panel.title = "Insert Image on Slide"
        panel.allowedContentTypes = [.image]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.resolvesAliases = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard CanvasSecurityLimits.canInsert(currentCount: totalEmbeddedImageCount) else {
            limitNotice = "Security limit reached: maximum \(CanvasSecurityLimits.maxObjectsPerFunction) embedded images allowed."
            return
        }
        let didAccess = url.startAccessingSecurityScopedResource()
        guard let rawImg = NSImage(contentsOf: url) else {
            if didAccess { url.stopAccessingSecurityScopedResource() }
            return
        }
        let upscaled = Self.upscaleHighQuality(rawImg, targetLongEdge: 3840)
        let aspect = max(0.3, min(3.0, rawImg.size.width / max(rawImg.size.height, 1)))
        let width: CGFloat = 380
        let height: CGFloat = (width / aspect).rounded()
        let count = currentSlideEmbeddedObjects.count
        let obj = CanvasEmbeddedObject(
            kind: .image(url),
            docX: 56 + CGFloat(count % 4) * 28,
            docY: 80 + CGFloat(count % 4) * 24,
            width: width,
            height: height
        )
        if didAccess { slideSecurityScopedURLs[obj.id] = url }
        slideHighResImages[obj.id] = upscaled
        var updated = currentSlideEmbeddedObjects
        updated.append(obj)
        slideDeck.updateCurrentEmbeddedObjects(updated)
        limitNotice = nil
    }

    public func insertEmbeddedVideoOnCurrentSlide() {
        guard CanvasSecurityLimits.canInsert(currentCount: totalEmbeddedVideoCount) else {
            limitNotice = "Security limit reached: maximum \(CanvasSecurityLimits.maxObjectsPerFunction) embedded videos allowed."
            return
        }
        let panel = NSOpenPanel()
        panel.title = "Insert Video on Slide"
        panel.allowedContentTypes = [.movie, .video, .audiovisualContent]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.resolvesAliases = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard CanvasSecurityLimits.canInsert(currentCount: totalEmbeddedVideoCount) else {
            limitNotice = "Security limit reached: maximum \(CanvasSecurityLimits.maxObjectsPerFunction) embedded videos allowed."
            return
        }
        let didAccess = url.startAccessingSecurityScopedResource()
        let avPlayer = AVPlayer(url: url)
        let count = currentSlideEmbeddedObjects.count
        let obj = CanvasEmbeddedObject(
            kind: .video(url),
            docX: 56 + CGFloat(count % 4) * 28,
            docY: 80 + CGFloat(count % 4) * 24,
            width: 420,
            height: 236
        )
        if didAccess { slideSecurityScopedURLs[obj.id] = url }
        slideVideoPlayers[obj.id] = avPlayer
        var updated = currentSlideEmbeddedObjects
        updated.append(obj)
        slideDeck.updateCurrentEmbeddedObjects(updated)
        limitNotice = nil
    }

    public func insertYouTubeOnCurrentSlide(_ rawURL: String) -> Bool {
        guard CanvasSecurityLimits.canInsert(currentCount: totalEmbeddedYouTubeCount) else {
            limitNotice = "Security limit reached: maximum \(CanvasSecurityLimits.maxObjectsPerFunction) embedded YouTube videos allowed."
            return false
        }
        guard let parsed = YouTubeURLParser.parse(rawURL) else {
            return false
        }
        let count = currentSlideEmbeddedObjects.count
        let obj = CanvasEmbeddedObject(
            kind: .youtube(videoID: parsed.videoID, embedURL: parsed.embedURL, originalURL: rawURL),
            docX: 56 + CGFloat(count % 4) * 28,
            docY: 80 + CGFloat(count % 4) * 24,
            width: 440,
            height: 248
        )
        var updated = currentSlideEmbeddedObjects
        updated.append(obj)
        slideDeck.updateCurrentEmbeddedObjects(updated)
        limitNotice = nil
        return true
    }

    public func insertTextboxOnCurrentSlide() {
        guard CanvasSecurityLimits.canInsert(currentCount: totalEmbeddedTextboxCount) else {
            limitNotice = "Security limit reached: maximum \(CanvasSecurityLimits.maxObjectsPerFunction) embedded textboxes allowed."
            return
        }
        let count = currentSlideEmbeddedObjects.count
        let obj = CanvasEmbeddedObject(
            kind: .textbox(text: ""),
            docX: 56 + CGFloat(count % 4) * 28,
            docY: 80 + CGFloat(count % 4) * 24,
            width: 340,
            height: 180
        )
        var updated = currentSlideEmbeddedObjects
        updated.append(obj)
        slideDeck.updateCurrentEmbeddedObjects(updated)
        limitNotice = nil
    }

    public func updateSlideTextboxContent(id: UUID, text: String) {
        var updated = currentSlideEmbeddedObjects
        guard let idx = updated.firstIndex(where: { $0.id == id }) else { return }
        switch updated[idx].kind {
        case .textbox(_, let borders):
            updated[idx].kind = .textbox(text: text, borders: borders)
            slideDeck.updateCurrentEmbeddedObjects(updated)
        case .shape(let kind, _, let isFilled):
            updated[idx].kind = .shape(kind: kind, text: text, isFilled: isFilled)
            slideDeck.updateCurrentEmbeddedObjects(updated)
        default:
            break
        }
    }

    public func updateSlideTextboxBorders(id: UUID, transform: (inout CanvasTextboxBorderVisibility) -> Void) {
        var updated = currentSlideEmbeddedObjects
        guard let idx = updated.firstIndex(where: { $0.id == id }) else { return }
        if case .textbox(let text, var borders) = updated[idx].kind {
            transform(&borders)
            updated[idx].kind = .textbox(text: text, borders: borders)
            slideDeck.updateCurrentEmbeddedObjects(updated)
        }
    }

    public func setSlideShapeFilled(id: UUID, isFilled: Bool) {
        var updated = currentSlideEmbeddedObjects
        guard let idx = updated.firstIndex(where: { $0.id == id }) else { return }
        if case .shape(let kind, let text, _) = updated[idx].kind {
            updated[idx].kind = .shape(kind: kind, text: text, isFilled: isFilled)
            slideDeck.updateCurrentEmbeddedObjects(updated)
        }
    }

    public func insertLineOnCurrentSlide() {
        guard CanvasSecurityLimits.canInsert(currentCount: totalEmbeddedLineCount) else {
            limitNotice = "Security limit reached: maximum \(CanvasSecurityLimits.maxObjectsPerFunction) embedded lines allowed."
            return
        }
        let count = currentSlideEmbeddedObjects.count
        let obj = CanvasEmbeddedObject(
            kind: .line,
            docX: 56 + CGFloat(count % 4) * 28,
            docY: 80 + CGFloat(count % 4) * 24,
            width: 320,
            height: 100
        )
        var updated = currentSlideEmbeddedObjects
        updated.append(obj)
        slideDeck.updateCurrentEmbeddedObjects(updated)
        limitNotice = nil
    }

    public func insertArrowOnCurrentSlide(style: CanvasArrowStyle) {
        guard CanvasSecurityLimits.canInsert(currentCount: totalEmbeddedArrowCount) else {
            limitNotice = "Security limit reached: maximum \(CanvasSecurityLimits.maxObjectsPerFunction) embedded arrows allowed."
            return
        }
        let count = currentSlideEmbeddedObjects.count
        let obj = CanvasEmbeddedObject(
            kind: .arrow(style: style),
            docX: 56 + CGFloat(count % 4) * 28,
            docY: 80 + CGFloat(count % 4) * 24,
            width: 320,
            height: 100
        )
        var updated = currentSlideEmbeddedObjects
        updated.append(obj)
        slideDeck.updateCurrentEmbeddedObjects(updated)
        limitNotice = nil
    }

    public func insertShapeOnCurrentSlide(kind: CanvasShapeKind) {
        guard CanvasSecurityLimits.canInsert(currentCount: totalEmbeddedShapeCount) else {
            limitNotice = "Security limit reached: maximum \(CanvasSecurityLimits.maxObjectsPerFunction) embedded shapes allowed."
            return
        }
        let count = currentSlideEmbeddedObjects.count
        let obj = CanvasEmbeddedObject(
            kind: .shape(kind: kind, text: "", isFilled: false),
            docX: 56 + CGFloat(count % 4) * 28,
            docY: 80 + CGFloat(count % 4) * 24,
            width: 240,
            height: 200
        )
        var updated = currentSlideEmbeddedObjects
        updated.append(obj)
        slideDeck.updateCurrentEmbeddedObjects(updated)
        limitNotice = nil
    }

    public func insertDrawingOnCurrentSlide() {
        guard CanvasSecurityLimits.canInsert(currentCount: totalEmbeddedDrawingCount) else {
            limitNotice = "Security limit reached: maximum \(CanvasSecurityLimits.maxObjectsPerFunction) drawings allowed."
            return
        }
        let count = currentSlideEmbeddedObjects.count
        let obj = CanvasEmbeddedObject(
            kind: .drawing(CanvasDrawingData()),
            docX: 56 + CGFloat(count % 4) * 28,
            docY: 80 + CGFloat(count % 4) * 24,
            width: 440,
            height: 300
        )
        var updated = currentSlideEmbeddedObjects
        updated.append(obj)
        slideDeck.updateCurrentEmbeddedObjects(updated)
        limitNotice = nil
    }

    public func updateSlideDrawing(id: UUID, data: CanvasDrawingData) {
        var updated = currentSlideEmbeddedObjects
        guard let idx = updated.firstIndex(where: { $0.id == id }) else { return }
        if case .drawing = updated[idx].kind {
            updated[idx].kind = .drawing(data)
            slideDeck.updateCurrentEmbeddedObjects(updated)
        }
    }

    public func setSlideDrawingFrameVisible(id: UUID, visible: Bool) {
        var updated = currentSlideEmbeddedObjects
        guard let idx = updated.firstIndex(where: { $0.id == id }) else { return }
        if case .drawing(var data) = updated[idx].kind {
            data.isFrameVisible = visible
            updated[idx].kind = .drawing(data)
            slideDeck.updateCurrentEmbeddedObjects(updated)
        }
    }

    public func reorderSlideObject(id: UUID, action: CanvasLayerOrderAction) {
        let reordered = CanvasLayerOrderMath.reorder(currentSlideEmbeddedObjects, id: id, action: action)
        slideDeck.updateCurrentEmbeddedObjects(reordered)
    }

    public func updateSlideObjectFrame(id: UUID, docX: CGFloat, docY: CGFloat, width: CGFloat, height: CGFloat) {
        var updated = currentSlideEmbeddedObjects
        guard let idx = updated.firstIndex(where: { $0.id == id }) else { return }
        updated[idx].docX = max(0, docX)
        updated[idx].docY = max(0, docY)
        updated[idx].width = min(max(width, 140), 960)
        updated[idx].height = min(max(height, 100), 720)
        slideDeck.updateCurrentEmbeddedObjects(updated)
    }

    public func updateSlideObjectRotation(id: UUID, degrees: Double) {
        var updated = currentSlideEmbeddedObjects
        guard let idx = updated.firstIndex(where: { $0.id == id }) else { return }
        updated[idx].rotationDegrees = CanvasRotationMath.normalizedDegrees(degrees)
        slideDeck.updateCurrentEmbeddedObjects(updated)
    }

    public func removeSlideObject(id: UUID) {
        cleanupEmbeddedObjectResources(id: id)
        var updated = currentSlideEmbeddedObjects
        updated.removeAll(where: { $0.id == id })
        slideDeck.updateCurrentEmbeddedObjects(updated)
        limitNotice = nil
    }

    private func cleanupEmbeddedObjectResources(id: UUID) {
        slideVideoPlayers[id]?.pause()
        slideVideoPlayers.removeValue(forKey: id)
        slideHighResImages.removeValue(forKey: id)
        if let scoped = slideSecurityScopedURLs.removeValue(forKey: id) {
            scoped.stopAccessingSecurityScopedResource()
        }
    }

    // MARK: - Playback Controls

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
        teardownBackdropPlayerOnly()
        for obj in currentSlideEmbeddedObjects {
            cleanupEmbeddedObjectResources(id: obj.id)
        }
        slideThumbnails.removeValue(forKey: slideDeck.currentSlide.id)
        slideDeck.updateCurrentText("")
        slideDeck.updateCurrentBackdrop(.none)
        slideDeck.updateCurrentEmbeddedObjects([])
        if resetCount {
            insertedBackdropCount = 0
            limitNotice = nil
        }
        statusMessage = "Slide \(slideDeck.selectedIndex + 1): Insert an image, video, or YouTube link."
    }

    private func teardownBackdropPlayerOnly() {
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
    }

    private static func upscaleHighQuality(_ image: NSImage, targetLongEdge: CGFloat) -> NSImage {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return image
        }
        let w = CGFloat(cgImage.width)
        let h = CGFloat(cgImage.height)
        let longEdge = max(w, h)
        guard longEdge > 0, longEdge < targetLongEdge else {
            return image
        }
        let scale = min(3.0, targetLongEdge / longEdge)
        let ciInput = CIImage(cgImage: cgImage)
        let lanczos = ciInput.applyingFilter("CILanczosScaleTransform", parameters: [
            kCIInputScaleKey: scale,
            kCIInputAspectRatioKey: 1.0
        ])
        let ciCtx = CIContext(options: [.useSoftwareRenderer: false])
        guard let outCG = ciCtx.createCGImage(lanczos, from: lanczos.extent) else {
            return image
        }
        return NSImage(cgImage: outCG, size: NSSize(width: lanczos.extent.width, height: lanczos.extent.height))
    }
}

public struct CanvasAVPlayerRepresentable: NSViewRepresentable {
    public let player: AVPlayer
    public let videoGravity: AVLayerVideoGravity

    public init(player: AVPlayer, videoGravity: AVLayerVideoGravity = .resizeAspect) {
        self.player = player
        self.videoGravity = videoGravity
    }

    public func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .none
        view.videoGravity = videoGravity
        view.player = player
        return view
    }

    public func updateNSView(_ nsView: AVPlayerView, context: Context) {
        if nsView.player !== player {
            nsView.player = player
        }
        if nsView.videoGravity != videoGravity {
            nsView.videoGravity = videoGravity
        }
    }
}
