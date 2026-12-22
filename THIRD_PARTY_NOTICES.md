# Third Party Notices — OrbPane

## Runtime Dependencies

OrbPane (`OrbPaneCore` and `OrbPaneApp`) has **zero third-party runtime Swift packages or embedded SDKs**. It links exclusively against Apple macOS system frameworks:

- `AppKit`
- `AVFoundation`
- `AVKit`
- `CoreGraphics`
- `CoreImage`
- `CoreMedia`
- `CoreVideo`
- `Foundation`
- `ScreenCaptureKit`
- `Security`
- `SwiftUI`
- `UniformTypeIdentifiers`
- `Vision`
- `WebKit`
- `Carbon` (HIToolbox, secure-input detection only)

## Optional YouTube Search and Embeds

When a user searches for or inserts a YouTube video in Studio Canvas, OrbPane loads content from YouTube (`www.youtube.com`, `www.youtube-nocookie.com`, `i.ytimg.com`). Use of YouTube is governed by the YouTube Terms of Service and the Google Privacy Policy.

## Optional User-Configured External APIs (BYOK AI Captions)

When a user explicitly enables **AI Captions**, grants opt-in consent, and configures their own API key(s) in macOS Keychain, OrbPane transmits post-recording audio over HTTPS solely to the user-selected API provider(s) (such as Google Gemini, Groq, OpenAI, or a custom HTTPS endpoint). Use of any third-party AI API is governed by that provider's terms of service and privacy policy.
