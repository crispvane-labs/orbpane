# Privacy Policy — OrbPane

OrbPane is built on a **local-first, zero-PII architecture**.

- **No Accounts or Tracking:** OrbPane does not require user accounts, does not collect analytics or crash telemetry, and does not embed third-party ad or tracking SDKs.
- **On-Device Processing:** Screen capture, virtual mouse pointer compositing, 2-second ephemeral keyboard shortcut badges, webcam Picture-in-Picture rendering, and Apple Vision person segmentation run 100% locally on your Mac.
- **Optional BYOK AI Captions:** Captions are **OFF by default**. When you explicitly opt in and configure your own AI API key(s), keys are stored locally in macOS Keychain (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`), and audio is transmitted strictly over HTTPS only to the endpoint(s) you configure. Settings shows the recipient (Google, Groq or OpenAI) next to each key. If one provider fails, the same audio is sent to the next key in your list.
- **Keyboard Shortcut HUD:** Only shortcuts with ⌘ or ⌃ and non-text keys (such as Esc, Return and arrows) are shown. Plain typing and input in secure fields are never shown, recorded or stored.
- **Optional YouTube Search and Embeds:** If you search for or insert a YouTube video in Studio Canvas, your Mac connects to YouTube (Google), which receives your search text, IP address and player activity under Google's privacy policy. OrbPane keeps no YouTube cookies on disk and contacts YouTube only when you use this feature.
- **Automated Decision-Making (Australian Privacy Act APP 1.7–1.9):** OrbPane does not use personal information to make automated decisions that have legal or similarly significant effects.

Public Privacy Policy & Support: https://crispvanelabs.com/orbpane/privacy
