import Foundation

public enum ButtonTitleFormatter {
    public static let tickPrefix = "✓ "

    /// Prepends "✓ " when a button is active/selected or clicked/pressed,
    /// without ever duplicating an existing tick prefix.
    public static func format(_ title: String, isActiveOrPressed: Bool) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        guard isActiveOrPressed else { return trimmed }
        if trimmed.hasPrefix("✓") {
            return trimmed
        }
        return "\(tickPrefix)\(trimmed)"
    }
}

public enum MenuBarCatalog {
    /// Alphabetically sorted top-level menu bar headers placed after the
    /// OS-mandatory app menu ("OrbPane").
    public static let alphabetizedHeaderTitles: [String] = [
        "Edit",
        "File",
        "Help",
        "Settings",
        "View",
        "Window"
    ]
}

public enum HelpTopic: String, CaseIterable, Identifiable, Sendable {
    case featuresAndUsageGuide
    case legalAndLicenses
    case privacyAndSecurity
    case reportAConcern
    case thirdPartyNoticesAndConsent

    public var id: String { rawValue }

    /// Strictly sorted alphabetically below the fixed macOS "Search Help" box.
    public static var sortedMenuTopics: [HelpTopic] {
        allCases.sorted { $0.menuTitle.localizedCaseInsensitiveCompare($1.menuTitle) == .orderedAscending }
    }

    public var menuTitle: String {
        switch self {
        case .featuresAndUsageGuide:
            return "Features and Usage guide"
        case .legalAndLicenses:
            return "Legal & Licenses"
        case .privacyAndSecurity:
            return "Privacy & Security"
        case .reportAConcern:
            return "Report a Concern"
        case .thirdPartyNoticesAndConsent:
            return "Third Party Notices & Consent"
        }
    }

    public var bodyText: String {
        switch self {
        case .featuresAndUsageGuide:
            return """
            OrbPane — Features and Usage Guide

            • Capture Modes: Full Screen, App Window, and Custom Region (exportable in 4K UHD, 1080p HD, or 720p HD YouTube-ready MP4).
            • App-Level Virtual Mouse Pointer: Resize and recolor your pointer inside recordings without modifying macOS system cursor settings.
            • Keyboard Shortcut HUD: Contrasting pressed-key pop-ups that fade away automatically after 2 seconds.
            • Picture-in-Picture (PiP) Bubble: Resizable, repositionable webcam bubble with Transparent (Person Only) or solid color backgrounds.
            • Canvas Text Mode & Media Backdrop: Type auto-scaling rich notes or play inserted videos behind the pinned PiP bubble.
            • Optional BYOK AI Captions: Toggleable in Settings with top-to-bottom fallback API keys stored in macOS Keychain.
            • Appearance: Use Settings → Switch Light/Dark modes to select Auto mode, Light mode, or Dark mode.
            """
        case .legalAndLicenses:
            return """
            Legal & Licenses

            OrbPane is developed by CrispVane Labs.
            The name "OrbPane", app icons, and store listing assets are reserved trademarks of CrispVane Labs.

            Documentation & Legal Notices:
            https://crispvanelabs.com/orbpane/docs
            """
        case .privacyAndSecurity:
            return """
            Privacy & Security

            • Local-First & Zero-PII: No accounts, no tracking, and no analytics telemetry.
            • On-Device Processing: Screen recording, virtual pointer compositing, 2-second ephemeral keystroke badges, and Vision person segmentation run locally on your Mac.
            • Optional AI Captions: Disabled by default. Keys are stored only in macOS Keychain, and explicit opt-in consent is required before any audio leaves your Mac to your chosen API endpoint.
            • Optional YouTube: If you search for or insert a YouTube video in Studio Canvas, your search text, IP address and player activity go to YouTube (Google) under Google's privacy policy. Nothing is sent to YouTube unless you use this feature.

            Privacy Policy:
            https://crispvanelabs.com/orbpane/privacy
            """
        case .reportAConcern:
            return """
            Report a Concern

            To report a bug, accessibility issue, or security vulnerability, please visit:
            https://crispvanelabs.com/orbpane/support

            Please do not include private API keys or sensitive personal information in support reports.
            """
        case .thirdPartyNoticesAndConsent:
            return """
            Third Party Notices & Consent

            • OrbPane Core uses native Apple macOS frameworks (SwiftUI, AppKit, ScreenCaptureKit, AVFoundation, Vision, CoreImage, Security/Keychain) with zero third-party runtime SDKs.
            • Optional BYOK AI Captions only communicate with third-party AI APIs (such as Google Gemini, Groq, or OpenAI-compatible endpoints) after you explicitly enable Captions, supply your own API key(s), and grant opt-in consent.
            • Optional YouTube search and embeds in Studio Canvas load content from YouTube (Google) through Apple's WebKit, only when you use them.
            """
        }
    }
}
