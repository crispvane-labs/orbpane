# OrbPane

**OrbPane** is a native, local-first, zero-PII macOS screen recorder built with Swift 6 (`arm64`, SwiftUI + AppKit Hybrid) for CrispVane Labs.

## Key Features

- **Flexible Screen Capture:** Record **Full Screen**, **App Window**, or an interactive **Custom Region** with independent **System Audio** and **Microphone** toggles.
- **YouTube-Ready Export Presets:** Export hardware-accelerated `.mp4` (H.264 High Profile default or HEVC, Rec.709, `48 kHz` stereo AAC, fast-start `moov` atom) in **4K UHD (`3840 × 2160`)**, **1080p HD (`1920 × 1080`)**, or **720p HD (`1280 × 720`)** to a persistent Security-Scoped Bookmark folder.
- **App-Level Virtual Mouse Pointer:** Resize (`1.0x–4.0x`) and recolor the pointer inside recordings without modifying macOS OS-level cursor settings.
- **Contrasting 2-Second Keyboard Shortcut HUD:** Ephemeral, high-contrast pop-ups for ⌘/⌃ shortcuts and non-text keys (plain typing is never shown) that auto-fade after `2.0` seconds (never logged or persisted to disk).
- **Resizable, Repositionable PiP Webcam Bubble:** Live draggable/resizable webcam bubble with on-device Apple `Vision` **Transparent Background (Person Only)** and **Solid Color** presets in **Circle** or **Rectangle** shapes.
- **Canvas Text Mode:** Scrollable rich note canvas behind the pinned PiP bubble with a top-left blinking cursor, dynamic auto-scaling font size (`112 pt` → `18 pt`), customizable Font Style/Color, inline images/videos, and live `NSTextContainer.exclusionPaths` wrap-around during scrolling.
- **Canvas Media Backdrop Mode:** Insert local images or playable videos behind the pinned PiP webcam bubble and record both simultaneously.
- **Optional Keychain-Backed BYOK AI Captions:** Disabled by default; explicit opt-in consent gate (Apple Guideline `5.1.2(i)`); `+` fallback API key chain evaluated top-to-bottom (Groq Whisper, Google Gemini, OpenAI, Custom OpenAI-compatible) outputting `.srt` and `.vtt` sidecar files.

## Build & Test

```bash
swift test
./scripts/build_app_bundle.sh debug                 # local, ad-hoc signed
SIGN_IDENTITY="Developer ID Application: …" ./scripts/build_app_bundle.sh release direct
SIGN_IDENTITY="Apple Distribution: …" PROVISION_PROFILE=OrbPane.provisionprofile \
  ./scripts/build_app_bundle.sh release mas
```

## Documentation, Privacy & Support

- Documentation: https://crispvanelabs.com/orbpane/docs
- Privacy Policy: https://crispvanelabs.com/orbpane/privacy
- Support & Security: https://crispvanelabs.com/orbpane/support
