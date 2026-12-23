import Foundation

public enum AppearanceMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case auto
    case light
    case dark

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .auto: return "Auto mode"
        case .light: return "Light mode"
        case .dark: return "Dark mode"
        }
    }
}

public enum CaptureMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case customRegion
    case appWindow
    case fullScreen

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .customRegion: return "Custom Region"
        case .appWindow: return "App Window"
        case .fullScreen: return "Full Screen"
        }
    }
}

public enum RecordingStartTimer: Int, Codable, CaseIterable, Sendable, Identifiable {
    case tenSeconds = 10

    public var id: Int { rawValue }
    public static let defaultCountdownSeconds: Int = 3

    public var displayTitle: String {
        switch self {
        case .tenSeconds: return "10 Seconds"
        }
    }
}

public enum YouTubeResolution: String, Codable, CaseIterable, Sendable, Identifiable {
    case uhd4K
    case hd1080p
    case hd720p

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .uhd4K: return "4K UHD (3840 × 2160)"
        case .hd1080p: return "1080p HD (1920 × 1080)"
        case .hd720p: return "720p HD (1280 × 720)"
        }
    }

    public var width: Int {
        switch self {
        case .uhd4K: return 3840
        case .hd1080p: return 1920
        case .hd720p: return 1280
        }
    }

    public var height: Int {
        switch self {
        case .uhd4K: return 2160
        case .hd1080p: return 1080
        case .hd720p: return 720
        }
    }

    public var targetVideoBitrate: Int {
        switch self {
        case .uhd4K: return 40_000_000
        case .hd1080p: return 12_000_000
        case .hd720p: return 7_500_000
        }
    }
}

public enum PiPShape: String, Codable, CaseIterable, Sendable, Identifiable {
    case circle
    case roundedRectangle

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .circle: return "Circle"
        case .roundedRectangle: return "Rectangle"
        }
    }
}

public enum PiPBackgroundMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case transparentPersonOnly
    case solidColor
    case originalCamera

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .transparentPersonOnly: return "Transparent (Person Only)"
        case .solidColor: return "Solid Color"
        case .originalCamera: return "Original Camera"
        }
    }
}

public enum RecordingFileSizeUnit: String, Codable, CaseIterable, Sendable, Identifiable {
    case megabytes
    case gigabytes

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .megabytes: return "MB"
        case .gigabytes: return "GB"
        }
    }

    public var bytesMultiplier: Int64 {
        switch self {
        case .megabytes: return 1_048_576
        case .gigabytes: return 1_073_741_824
        }
    }
}

public enum CanvasMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case screenCapture
    case textMode
    case mediaBackdrop

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .screenCapture: return "Screen Capture"
        case .textMode: return "Text Mode"
        case .mediaBackdrop: return "Slides"
        }
    }
}

public struct AppSettings: Codable, Equatable, Sendable {
    public var appearanceMode: AppearanceMode
    public var captureMode: CaptureMode
    public var customRegion: NormalizedRegionRect
    public var youtubeResolution: YouTubeResolution
    public var youtubeCodec: YouTubeVideoCodec
    public var youtubeFrameRate: Int
    public var recordSystemAudio: Bool
    public var recordMicrophone: Bool

    public var virtualPointerEnabled: Bool
    public var virtualPointerScale: Double
    public var virtualPointerColorHex: String
    public var virtualPointerOutlineColorHex: String
    public var virtualPointerClickRingColorHex: String

    /// Default recording countdown is fixed at 3 seconds; when true, uses 10 seconds.
    public var useTenSecondTimer: Bool

    /// Optional recording auto-stop caps (`0` means unlimited).
    public var maxRecordingFileSizeValue: Int
    public var maxRecordingFileSizeUnit: RecordingFileSizeUnit
    public var maxRecordingDurationMinutes: Int

    public var maxRecordingFileSizeBytes: Int64? {
        guard maxRecordingFileSizeValue > 0 else { return nil }
        return Int64(maxRecordingFileSizeValue) * maxRecordingFileSizeUnit.bytesMultiplier
    }

    public var maxRecordingDurationSeconds: Int? {
        guard maxRecordingDurationMinutes > 0 else { return nil }
        return maxRecordingDurationMinutes * 60
    }

    public var effectiveRecordingCountdownSeconds: Int {
        useTenSecondTimer ? RecordingStartTimer.tenSeconds.rawValue : RecordingStartTimer.defaultCountdownSeconds
    }

    public var keystrokeHUDEnabled: Bool
    public var keystrokeHUDFadeSeconds: Double
    public var keystrokeHUDNormalizedX: Double
    public var keystrokeHUDNormalizedY: Double
    public var keystrokeHUDDisplayID: UInt32?
    public var keystrokeHUDScale: Double

    public var pipEnabled: Bool
    public var pipShape: PiPShape
    public var pipBackgroundMode: PiPBackgroundMode
    public var pipSolidColorHex: String
    public var pipNormalizedX: Double
    public var pipNormalizedY: Double
    public var pipNormalizedWidth: Double
    public var pipNormalizedHeight: Double
    public var pipIsCustomPositioned: Bool
    public var pipDisplayID: UInt32?

    public var menuBarWidgetNormalizedX: Double?
    public var menuBarWidgetNormalizedY: Double?
    public var menuBarWidgetDisplayID: UInt32?
    public var menuBarWidgetWidth: Double
    public var menuBarWidgetHeight: Double

    public var canvasMode: CanvasMode
    public var textFontFamily: String
    public var textFontColorHex: String
    public var maxSlidesLimit: Int

    public var captionsEnabled: Bool
    public var captionsConsentGranted: Bool
    public var captionKeySlots: [CaptionAPIKeySlot]
    public var shortcutMappings: ShortcutMappingTable

    public init(
        appearanceMode: AppearanceMode = .auto,
        captureMode: CaptureMode = .fullScreen,
        customRegion: NormalizedRegionRect = NormalizedRegionRect(),
        youtubeResolution: YouTubeResolution = .hd1080p,
        youtubeCodec: YouTubeVideoCodec = .h264,
        youtubeFrameRate: Int = 30,
        recordSystemAudio: Bool = true,
        recordMicrophone: Bool = true,
        virtualPointerEnabled: Bool = true,
        virtualPointerScale: Double = 1.5,
        virtualPointerColorHex: String = "#000000",
        virtualPointerOutlineColorHex: String = NoteFontColorPresets.autoContrastToken,
        virtualPointerClickRingColorHex: String = "#FF3B30",
        useTenSecondTimer: Bool = false,
        maxRecordingFileSizeValue: Int = 0,
        maxRecordingFileSizeUnit: RecordingFileSizeUnit = .gigabytes,
        maxRecordingDurationMinutes: Int = 0,
        keystrokeHUDEnabled: Bool = true,
        keystrokeHUDFadeSeconds: Double = 2.0,
        keystrokeHUDNormalizedX: Double = KeystrokeHUDPlacementMath.defaultNormalizedX,
        keystrokeHUDNormalizedY: Double = KeystrokeHUDPlacementMath.defaultNormalizedY,
        keystrokeHUDDisplayID: UInt32? = nil,
        keystrokeHUDScale: Double = 1.0,
        pipEnabled: Bool = true,
        pipShape: PiPShape = .circle,
        pipBackgroundMode: PiPBackgroundMode = .transparentPersonOnly,
        pipSolidColorHex: String = "#000000",
        pipNormalizedX: Double = 0.78,
        pipNormalizedY: Double = 0.72,
        pipNormalizedWidth: Double = 0.18,
        pipNormalizedHeight: Double = 0.24,
        pipIsCustomPositioned: Bool = false,
        pipDisplayID: UInt32? = nil,
        menuBarWidgetNormalizedX: Double? = nil,
        menuBarWidgetNormalizedY: Double? = nil,
        menuBarWidgetDisplayID: UInt32? = nil,
        menuBarWidgetWidth: Double = 216.0,
        menuBarWidgetHeight: Double = 28.0,
        canvasMode: CanvasMode = .screenCapture,
        textFontFamily: String = "System Sans",
        textFontColorHex: String = NoteFontColorPresets.autoContrastToken,
        maxSlidesLimit: Int = CanvasSecurityLimits.defaultMaxSlidesLimit,
        captionsEnabled: Bool = false,
        captionsConsentGranted: Bool = false,
        captionKeySlots: [CaptionAPIKeySlot] = [CaptionAPIKeySlot(id: CaptionAPIKeySlot.defaultPrimaryID, provider: .groqWhisper)],
        shortcutMappings: ShortcutMappingTable = ShortcutMappingTable()
    ) {
        self.appearanceMode = appearanceMode
        self.captureMode = captureMode
        self.customRegion = customRegion
        self.youtubeResolution = youtubeResolution
        self.youtubeCodec = youtubeCodec
        self.youtubeFrameRate = youtubeFrameRate == 60 ? 60 : 30
        self.recordSystemAudio = recordSystemAudio
        self.recordMicrophone = recordMicrophone
        self.virtualPointerEnabled = virtualPointerEnabled
        self.virtualPointerScale = min(max(virtualPointerScale, 1.0), 4.0)
        self.virtualPointerColorHex = virtualPointerColorHex
        self.virtualPointerOutlineColorHex = virtualPointerOutlineColorHex
        self.virtualPointerClickRingColorHex = virtualPointerClickRingColorHex
        self.useTenSecondTimer = useTenSecondTimer
        self.maxRecordingFileSizeValue = max(0, min(maxRecordingFileSizeValue, 999_999))
        self.maxRecordingFileSizeUnit = maxRecordingFileSizeUnit
        self.maxRecordingDurationMinutes = max(0, min(maxRecordingDurationMinutes, 1_440))
        self.keystrokeHUDEnabled = keystrokeHUDEnabled
        self.keystrokeHUDFadeSeconds = max(keystrokeHUDFadeSeconds, 0.5)
        self.keystrokeHUDNormalizedX = min(max(keystrokeHUDNormalizedX, 0.0), 1.0)
        self.keystrokeHUDNormalizedY = min(max(keystrokeHUDNormalizedY, 0.0), 1.0)
        self.keystrokeHUDDisplayID = keystrokeHUDDisplayID
        self.keystrokeHUDScale = min(max(keystrokeHUDScale, 0.6), 2.5)
        self.pipEnabled = pipEnabled
        self.pipShape = pipShape
        self.pipBackgroundMode = pipBackgroundMode
        self.pipSolidColorHex = pipSolidColorHex
        self.pipNormalizedX = min(max(pipNormalizedX, 0.0), 1.0)
        self.pipNormalizedY = min(max(pipNormalizedY, 0.0), 1.0)
        self.pipNormalizedWidth = min(max(pipNormalizedWidth, 0.08), 0.6)
        self.pipNormalizedHeight = min(max(pipNormalizedHeight, 0.08), 0.6)
        self.pipIsCustomPositioned = pipIsCustomPositioned
        self.pipDisplayID = pipDisplayID
        self.menuBarWidgetNormalizedX = menuBarWidgetNormalizedX.map { min(max($0, 0.0), 1.0) }
        self.menuBarWidgetNormalizedY = menuBarWidgetNormalizedY.map { min(max($0, 0.0), 1.0) }
        self.menuBarWidgetDisplayID = menuBarWidgetDisplayID
        self.menuBarWidgetWidth = min(max(menuBarWidgetWidth, 150.0), 520.0)
        self.menuBarWidgetHeight = min(max(menuBarWidgetHeight, 24.0), 96.0)
        self.canvasMode = canvasMode
        self.textFontFamily = textFontFamily
        self.textFontColorHex = textFontColorHex
        self.maxSlidesLimit = max(1, min(maxSlidesLimit, 99_999))
        self.captionsEnabled = captionsEnabled
        self.captionsConsentGranted = captionsConsentGranted
        self.captionKeySlots = captionKeySlots.isEmpty
            ? [CaptionAPIKeySlot(id: CaptionAPIKeySlot.defaultPrimaryID, provider: .groqWhisper)]
            : captionKeySlots
        self.shortcutMappings = shortcutMappings
    }

    /// Field-tolerant decoding. A missing or unreadable field falls back to its own default instead of
    /// failing the whole decode, which would silently reset every setting (and orphan BYOK Keychain
    /// items) whenever a release adds a field. Routing through the memberwise initializer re-applies
    /// all range clamps to persisted values.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            ((try? c.decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback
        }
        self.init(
            appearanceMode: value(.appearanceMode, d.appearanceMode),
            captureMode: value(.captureMode, d.captureMode),
            customRegion: value(.customRegion, d.customRegion),
            youtubeResolution: value(.youtubeResolution, d.youtubeResolution),
            youtubeCodec: value(.youtubeCodec, d.youtubeCodec),
            youtubeFrameRate: value(.youtubeFrameRate, d.youtubeFrameRate),
            recordSystemAudio: value(.recordSystemAudio, d.recordSystemAudio),
            recordMicrophone: value(.recordMicrophone, d.recordMicrophone),
            virtualPointerEnabled: value(.virtualPointerEnabled, d.virtualPointerEnabled),
            virtualPointerScale: value(.virtualPointerScale, d.virtualPointerScale),
            virtualPointerColorHex: value(.virtualPointerColorHex, d.virtualPointerColorHex),
            virtualPointerOutlineColorHex: value(.virtualPointerOutlineColorHex, d.virtualPointerOutlineColorHex),
            virtualPointerClickRingColorHex: value(.virtualPointerClickRingColorHex, d.virtualPointerClickRingColorHex),
            useTenSecondTimer: value(.useTenSecondTimer, d.useTenSecondTimer),
            maxRecordingFileSizeValue: value(.maxRecordingFileSizeValue, d.maxRecordingFileSizeValue),
            maxRecordingFileSizeUnit: value(.maxRecordingFileSizeUnit, d.maxRecordingFileSizeUnit),
            maxRecordingDurationMinutes: value(.maxRecordingDurationMinutes, d.maxRecordingDurationMinutes),
            keystrokeHUDEnabled: value(.keystrokeHUDEnabled, d.keystrokeHUDEnabled),
            keystrokeHUDFadeSeconds: value(.keystrokeHUDFadeSeconds, d.keystrokeHUDFadeSeconds),
            keystrokeHUDNormalizedX: value(.keystrokeHUDNormalizedX, d.keystrokeHUDNormalizedX),
            keystrokeHUDNormalizedY: value(.keystrokeHUDNormalizedY, d.keystrokeHUDNormalizedY),
            keystrokeHUDDisplayID: value(.keystrokeHUDDisplayID, d.keystrokeHUDDisplayID),
            keystrokeHUDScale: value(.keystrokeHUDScale, d.keystrokeHUDScale),
            pipEnabled: value(.pipEnabled, d.pipEnabled),
            pipShape: value(.pipShape, d.pipShape),
            pipBackgroundMode: value(.pipBackgroundMode, d.pipBackgroundMode),
            pipSolidColorHex: value(.pipSolidColorHex, d.pipSolidColorHex),
            pipNormalizedX: value(.pipNormalizedX, d.pipNormalizedX),
            pipNormalizedY: value(.pipNormalizedY, d.pipNormalizedY),
            pipNormalizedWidth: value(.pipNormalizedWidth, d.pipNormalizedWidth),
            pipNormalizedHeight: value(.pipNormalizedHeight, d.pipNormalizedHeight),
            pipIsCustomPositioned: value(.pipIsCustomPositioned, d.pipIsCustomPositioned),
            pipDisplayID: value(.pipDisplayID, d.pipDisplayID),
            menuBarWidgetNormalizedX: value(.menuBarWidgetNormalizedX, d.menuBarWidgetNormalizedX),
            menuBarWidgetNormalizedY: value(.menuBarWidgetNormalizedY, d.menuBarWidgetNormalizedY),
            menuBarWidgetDisplayID: value(.menuBarWidgetDisplayID, d.menuBarWidgetDisplayID),
            menuBarWidgetWidth: value(.menuBarWidgetWidth, d.menuBarWidgetWidth),
            menuBarWidgetHeight: value(.menuBarWidgetHeight, d.menuBarWidgetHeight),
            canvasMode: value(.canvasMode, d.canvasMode),
            textFontFamily: value(.textFontFamily, d.textFontFamily),
            textFontColorHex: value(.textFontColorHex, d.textFontColorHex),
            maxSlidesLimit: value(.maxSlidesLimit, d.maxSlidesLimit),
            captionsEnabled: value(.captionsEnabled, d.captionsEnabled),
            captionsConsentGranted: value(.captionsConsentGranted, d.captionsConsentGranted),
            captionKeySlots: value(.captionKeySlots, d.captionKeySlots),
            shortcutMappings: value(.shortcutMappings, d.shortcutMappings)
        )
    }
}
